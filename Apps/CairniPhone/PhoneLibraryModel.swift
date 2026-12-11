import Foundation
import Observation
import CairnLibrary

/// Reads the shared iCloud Drive › Cairn library for the iPhone shell. It does not edit items.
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
            switch availability {
            case .downloading(let url):
                if libraryStore?.root != url {
                    await load(url, location: .local(url), generation: generation)
                }
                guard generation == self.generation, !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(2))
            case .iCloud(let url):
                await load(url, location: .iCloud(url), generation: generation)
                return
            case .unavailable(let url):
                await load(url, location: .local(url), generation: generation)
                return
            }
        }
    }

    private func load(_ url: URL, location: LibraryLocation, generation: Int) async {
        let result = await Task.detached {
            Result {
                let library = LibraryStore(root: url)
                // Same open as the Mac: create the folder scaffold if it is missing. Does not edit items.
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
        watcher = LibraryWatcher(location: location) { [weak self] in
            Task { @MainActor in
                guard let self, generation == self.generation else { return }
                self.refresh()
            }
        }
    }

    private func stopWatcher() {
        watcher?.stop()
        watcher = nil
    }
}
