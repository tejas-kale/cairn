import AppKit
import Foundation
import Observation
import CairnModel
import CairnLibrary
import CairnMetadata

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

enum AddSheetMode: Identifiable, Hashable {
    case add
    case lookUpAgain(StoredItem)

    var id: String {
        switch self {
        case .add: "add"
        case .lookUpAgain(let stored): "lookup-\(stored.id.uuidString)"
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
    var activeAddSheet: AddSheetMode?

    let rateLimiter: RateLimiter
    let coverCache: CoverCache
    let searchCoordinator: MetadataSearchCoordinator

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

    init() {
        let limiter = RateLimiter()
        self.rateLimiter = limiter
        self.coverCache = CoverCache(rateLimiter: limiter)
        self.searchCoordinator = MetadataSearchCoordinator(sources: [
            OpenLibraryClient(rateLimiter: limiter)
        ])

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

    func openAddSheet() {
        activeAddSheet = .add
    }

    func openLookUpAgain(for stored: StoredItem) {
        activeAddSheet = .lookUpAgain(stored)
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

    func searchMetadata(query: String, typeFilter: ItemType? = nil) async throws -> MetadataSearchResult {
        try await searchCoordinator.search(query: query, typeFilter: typeFilter)
    }

    func addCandidate(_ candidate: LookupCandidate, queuePosition: QueuePosition = .bottom) async {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            let hydrated = try await searchCoordinator.hydrateIfNeeded(candidate)
            if let coverURL = hydrated.coverURL {
                let cache = coverCache
                Task { _ = try? await cache.data(for: coverURL) }
            }
            let item = hydrated.makeItem(added: .today())
            try libraryStore.addItem(ItemDocument(item: item, body: ""), queuePosition: queuePosition)
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not add item: \(error.localizedDescription)"
        }
    }

    func applyMatch(_ candidate: LookupCandidate, to existing: StoredItem) async {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            let hydrated = try await searchCoordinator.hydrateIfNeeded(candidate)
            if let coverURL = hydrated.coverURL {
                let cache = coverCache
                Task { _ = try? await cache.data(for: coverURL) }
            }
            let updatedItem = hydrated.applyingMatch(to: existing.item)
            let updatedDoc = ItemDocument(item: updatedItem, body: existing.document.body)
            try libraryStore.updateItem(updatedDoc, at: existing.url)
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not update item match: \(error.localizedDescription)"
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
