import AppKit
import Foundation
import Observation
import CairnModel
import CairnLibrary

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case queue
    case now
    case lookBack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .queue: "Queue"
        case .now: "Now"
        case .lookBack: "Look-back"
        }
    }

    var systemImage: String {
        switch self {
        case .queue: "list.bullet"
        case .now: "play.circle"
        case .lookBack: "calendar"
        }
    }
}

@Observable
@MainActor
final class AppModel {
    enum Phase: Equatable {
        case opening
        case ready(LibraryLocation)
    }

    private(set) var phase: Phase = .opening
    private(set) var snapshot = LibrarySnapshot(items: [], queueOrder: [], config: .default)
    private(set) var errorMessage: String?
    var selectedSection: SidebarSection = .queue
    var showingAddByHand = false

    private let folderStore = LibraryFolderStore()
    private var libraryStore: LibraryStore?
    private var watcher: LibraryWatcher?
    private var identityObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var opening = false
    private var reloadTask: Task<Void, Never>?

    var location: LibraryLocation? {
        if case .ready(let loc) = phase { loc } else { nil }
    }

    var isLocalFallback: Bool {
        if case .local = location { return true }
        return false
    }

    var queuedItems: [StoredItem] {
        snapshot.queuedItems
    }

    var ignoredIDCount: Int {
        snapshot.config.ignoredIDCount
    }

    init() {
        identityObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.openLibrary() }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        openLibrary()
    }

    func openLibrary() {
        guard !opening else { return }
        opening = true
        let store = folderStore

        Task { @MainActor in
            defer { opening = false }
            let result: Result<(LibraryLocation, LibrarySnapshot), Error> = await Task.detached {
                Result {
                    let loc = store.resolve()
                    let lib = LibraryStore(root: loc.url)
                    try lib.initializeIfNeeded()
                    let snap = try lib.loadAll()
                    return (loc, snap)
                }
            }.value

            switch result {
            case .failure(let error):
                errorMessage = "Could not open library: \(error.localizedDescription)"
            case .success(let (loc, snap)):
                errorMessage = nil
                phase = .ready(loc)
                libraryStore = LibraryStore(root: loc.url)
                snapshot = snap
                startWatcher(at: loc)
            }
        }
    }

    func refresh() {
        guard let libraryStore else { return }
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            let result: Result<LibrarySnapshot, Error> = await Task.detached {
                Result { try libraryStore.loadAll() }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .failure(let error):
                self.errorMessage = "Refresh failed: \(error.localizedDescription)"
            case .success(let snap):
                self.snapshot = snap
                if self.errorMessage?.hasPrefix("Refresh failed:") == true {
                    self.errorMessage = nil
                }
            }
        }
    }

    func addItemByHand(type: ItemType, title: String, year: Int?, creator: String?) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let cleanCreator = creator?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = Item(
            type: type,
            title: cleanTitle,
            creator: cleanCreator?.isEmpty == true ? nil : cleanCreator,
            year: year,
            added: .today()
        )
        do {
            try libraryStore.addItem(ItemDocument(item: item, body: ""))
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not add item: \(error.localizedDescription)"
        }
    }

    func deleteItem(_ stored: StoredItem, undoManager: UndoManager?) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            let record = try ItemDeleter(libraryStore: libraryStore).delete(stored)
            snapshot.items.removeAll { $0.id == stored.id }
            snapshot.queueOrder.removeAll { $0 == stored.id }
            snapshot.config.addIgnoredIDs(stored.item.ids)
            errorMessage = nil

            undoManager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.restoreDeletedItem(record, undoManager: undoManager)
                }
            }
            undoManager?.setActionName("Delete \(stored.item.title)")
            refresh()
        } catch {
            errorMessage = "Could not delete item: \(error.localizedDescription)"
        }
    }

    private func restoreDeletedItem(_ record: DeletedItemUndoRecord, undoManager: UndoManager?) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            let restored = try ItemDeleter(libraryStore: libraryStore).restore(record)
            if !snapshot.items.contains(where: { $0.id == restored.id }) {
                snapshot.items.append(restored)
            }
            if let originalIndex = record.originalQueueIndex {
                snapshot.queueOrder.removeAll { $0 == restored.id }
                let clamped = min(max(0, originalIndex), snapshot.queueOrder.count)
                snapshot.queueOrder.insert(restored.id, at: clamped)
            }
            snapshot.config.removeIgnoredIDs(record.addedIgnoredIDs)
            errorMessage = nil

            undoManager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.deleteItem(restored, undoManager: undoManager)
                }
            }
            undoManager?.setActionName("Delete \(record.document.item.title)")
            refresh()
        } catch {
            errorMessage = "Could not restore item: \(error.localizedDescription)"
        }
    }

    func clearIgnoredIDs() {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            try ItemDeleter(libraryStore: libraryStore).clearIgnoredIDs()
            snapshot.config.ignoredIDs = [:]
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not clear ignored IDs: \(error.localizedDescription)"
        }
    }

    private func startWatcher(at location: LibraryLocation) {
        watcher?.stop()
        watcher = LibraryWatcher(
            location: location,
            onChange: { [weak self] in
                Task { @MainActor in self?.refresh() }
            },
            onConflicts: { [weak self] urls in
                for url in urls {
                    _ = try? ConflictResolver.resolve(url)
                }
                Task { @MainActor in self?.refresh() }
            }
        )
    }
}
