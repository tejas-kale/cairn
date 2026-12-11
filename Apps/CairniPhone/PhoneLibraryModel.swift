import Foundation
import Observation
import CairnLibrary
import CairnModel

/// Reads and writes the shared iCloud Drive › Cairn library on the iPhone (spec-v2 §6, §7).
@Observable
@MainActor
final class PhoneLibraryModel {
    enum Phase: Equatable {
        case opening
        case ready
    }

    private(set) var phase: Phase = .opening
    private(set) var availability: LibraryAvailability?
    private(set) var snapshot = LibrarySnapshot(items: [], queueOrder: [], config: .default)
    private(set) var errorMessage: String?

    private let folderStore: LibraryFolderStore
    private var libraryStore: LibraryStore?
    private var watcher: LibraryWatcher?
    private var openTask: Task<Void, Never>?
    private var generation = 0
    private var identityObserver: NSObjectProtocol?

    init(folderStore: LibraryFolderStore = LibraryFolderStore()) {
        self.folderStore = folderStore
        identityObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.openLibrary() }
        }
        openLibrary()
    }

    var inProgressRows: [NowListRow] { snapshot.inProgressRows }
    var pausedRows: [NowListRow] { snapshot.pausedRows }
    var pace: PaceSettings { snapshot.config.pace }

    func item(for id: UUID) -> StoredItem? {
        snapshot.items.first { $0.id == id }
    }

    // MARK: - Editing items

    func logProgress(_ progress: AttemptProgress, for id: UUID) {
        mutate(id) { try $0.logProgress(progress) }
    }

    /// +1: one day's pace for books, one episode or one lesson.
    func plusOne(for id: UUID) {
        guard let position = item(for: id)?.item.progressPosition(pace: pace) else { return }
        logProgress(position.plusOneProgress, for: id)
    }

    func pause(_ id: UUID) {
        mutate(id) { try $0.pause() }
    }

    func resume(_ id: UUID) {
        mutate(id) { try $0.resume() }
    }

    func finish(_ id: UUID, on date: CalendarDate = .today()) {
        mutate(id) { try $0.finish(on: .day(date)) }
    }

    func drop(_ id: UUID, on date: CalendarDate = .today()) {
        mutate(id) { try $0.drop(on: .day(date)) }
    }

    /// Writes one item file through the same store as the Mac, then reloads.
    private func mutate(_ id: UUID, transform: (inout Item) throws -> Void) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        guard let stored = item(for: id) else { return }
        do {
            let updated = try libraryStore.mutateItem(stored, transform: transform)
            if let index = snapshot.items.firstIndex(where: { $0.id == updated.id }) {
                snapshot.items[index] = updated
            }
            if errorMessage?.hasPrefix("Could not save") == true {
                errorMessage = nil
            }
            refresh()
        } catch {
            errorMessage = "Could not save \(stored.item.title): \(error.localizedDescription)"
        }
    }

    func applicationBecameActive() {
        if libraryStore != nil {
            refresh()
        } else {
            openLibrary()
        }
    }

    func openLibrary() {
        generation += 1
        let generation = generation
        libraryStore = nil
        stopWatcher()
        openTask?.cancel()
        let store = folderStore
        openTask = Task { [weak self] in
            await self?.resolveAndLoad(store, generation: generation)
        }
    }

    func refresh() {
        guard let libraryStore else { return }
        let generation = generation
        Task { [weak self] in
            let result = await Task.detached {
                Result { try libraryStore.loadAll() }
            }.value
            guard let self, generation == self.generation else { return }
            switch result {
            case .failure(let error):
                self.errorMessage = "Refresh failed: \(error.localizedDescription)"
            case .success(let snapshot):
                self.snapshot = snapshot
                if self.errorMessage?.hasPrefix("Refresh failed:") == true {
                    self.errorMessage = nil
                }
            }
        }
    }

    private func resolveAndLoad(_ store: LibraryFolderStore, generation: Int) async {
        while generation == self.generation, !Task.isCancelled {
            let availability = await Task.detached {
                store.resolveAvailability()
            }.value
            guard generation == self.generation, !Task.isCancelled else { return }
            self.availability = availability
            let location = availability.location
            switch availability {
            case .downloading:
                if libraryStore?.root != location.url {
                    await load(location, generation: generation)
                }
                guard generation == self.generation, !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(2))
            case .iCloud, .unavailable, .fixed:
                await load(location, generation: generation)
                return
            }
        }
    }

    private func load(_ location: LibraryLocation, generation: Int) async {
        let url = location.url
        let result = await Task.detached {
            Result {
                let library = LibraryStore(root: url)
                // Same open as the Mac: create the folder scaffold if it is missing.
                try library.initializeIfNeeded()
                return try library.loadAll()
            }
        }.value
        guard generation == self.generation, !Task.isCancelled else { return }
        switch result {
        case .failure(let error):
            errorMessage = "Could not open library: \(error.localizedDescription)"
            phase = .ready
        case .success(let snapshot):
            errorMessage = nil
            self.snapshot = snapshot
            libraryStore = LibraryStore(root: url)
            phase = .ready
            startWatcher(at: location, generation: generation)
        }
    }

    private func startWatcher(at location: LibraryLocation, generation: Int) {
        stopWatcher()
        watcher = LibraryWatcher(
            location: location,
            onChange: { [weak self] in
                Task { @MainActor in
                    guard let self, generation == self.generation else { return }
                    self.refresh()
                }
            },
            onConflicts: { [weak self] urls in
                // The Mac and iPhone changed an item before iCloud synced: merge without asking (spec-v2 §7).
                for url in urls {
                    _ = try? ConflictResolver.resolve(url)
                }
                Task { @MainActor in
                    guard let self, generation == self.generation else { return }
                    self.refresh()
                }
            }
        )
    }

    private func stopWatcher() {
        watcher?.stop()
        watcher = nil
    }
}
