import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import CairnModel
import CairnLibrary
import CairnQueue
import CairnNotifications
import CairnMetadata
import CairnPieces
import CairnImport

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
    case sharedURL(URL)

    var id: String {
        switch self {
        case .add: "add"
        case .lookUpAgain(let stored): "lookup-\(stored.id.uuidString)"
        case .sharedURL(let url): "shared-\(url.absoluteString)"
        }
    }
}

struct ReviewListSheet: Identifiable, Hashable {
    let url: URL
    var id: String { url.path }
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
    private(set) var pieces: [Piece] = []
    private(set) var clippingsFolderURL: URL
    private(set) var isUsingCustomClippingsBookmark: Bool
    private(set) var clippingsStatusMessage: String?
    private(set) var deepwellFolderURL: URL?
    private(set) var isUsingCustomDeepwellBookmark: Bool
    private(set) var deepwellStatusMessage: String?
    private(set) var errorMessage: String?
    var selectedSection: SidebarSection = .queue
    var queuePath: [UUID] = []
    var nowPath: [UUID] = []
    var lookBackPath: [UUID] = []
    var activeAddSheet: AddSheetMode?
    var activeReviewSheet: ReviewListSheet?
    /// The first-run guide while it is showing (spec §12.4); nil once finished or dismissed.
    private(set) var firstRunGuide: FirstRunGuide?

    private(set) var isImporting = false
    private(set) var importProgress: ImportProgress?
    /// The service being imported, such as "Goodreads" or "IMDb", for progress text.
    private(set) var importingServiceName: String?
    private(set) var lastImportReport: ImportReport?
    private(set) var pendingReviewLists: [(url: URL, list: ReviewList)] = []

    let rateLimiter: RateLimiter
    let coverCache: CoverCache
    let searchCoordinator: MetadataSearchCoordinator
    private let openLibraryClient: OpenLibraryClient
    let linkResolver: LinkResolver
    private let tmdbClient: TMDBClient?

    private let folderStore = LibraryFolderStore()
    private let bookmarkStore = BookmarkStore()
    private var libraryStore: LibraryStore?
    private var watcher: LibraryWatcher?
    private var clippingsWatcher: DebouncedFolderWatcher?
    private var clippingsAccess: SecurityScopedAccess?
    private var watchedClippingsURL: URL?
    private var deepwellWatcher: DebouncedFolderWatcher?
    private var deepwellAccess: SecurityScopedAccess?
    private var watchedDeepwellURL: URL?
    private var clippingsPieces: [Piece] = []
    private var deepwellPieces: [Piece] = []
    private var identityObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var opening = false
    private var isRefreshingTMDB = false
    private var reloadTask: Task<Void, Never>?
    private var clippingsReloadTask: Task<Void, Never>?
    private var deepwellReloadTask: Task<Void, Never>?
    private var pendingSharedURLs: [URL] = []
    private let deadlineScheduler: DeadlineReminderScheduler
    private var pendingOpenItemID: UUID?

    var location: LibraryLocation? {
        if case .ready(let loc) = phase { loc } else { nil }
    }

    var isLocalFallback: Bool {
        if case .local = location { return true }
        return false
    }

    var queuedItems: [StoredItem] {
        queuedEntries().map(\.element)
    }

    func queuedEntries(typeFilter: ItemType? = nil) -> [RankedQueueItem<StoredItem>] {
        QueueEngine.orderedItems(
            snapshot.items,
            queueOrder: snapshot.queueOrder,
            typeFilter: typeFilter,
            item: \.item
        )
    }

    func liftedQueueEntries(
        typeFilter: ItemType? = nil,
        today: CalendarDate = .today()
    ) -> [LiftedQueueItem<StoredItem>] {
        DeadlineEngine.liftedItems(
            from: queuedEntries(typeFilter: typeFilter),
            pace: snapshot.config.pace,
            today: today,
            item: \.item
        )
    }

    func missedDeadlineItems(today: CalendarDate = .today()) -> [StoredItem] {
        DeadlineEngine.missedDeadlineItems(
            from: snapshot.items,
            today: today,
            item: \.item
        )
    }

    var ignoredIDCount: Int {
        snapshot.config.ignoredIDCount
    }

    var pendingReviewRowCount: Int {
        pendingReviewLists.reduce(0) { $0 + $1.list.pendingRows.count }
    }

    var nowItems: [StoredItem] {
        snapshot.nowItems
    }

    func item(for id: UUID) -> StoredItem? {
        snapshot.items.first { $0.id == id }
    }

    init(deadlineScheduler: DeadlineReminderScheduler = DeadlineReminderScheduler()) {
        self.deadlineScheduler = deadlineScheduler
        let resolvedClippings = bookmarkStore.resolveClippings()
        self.clippingsFolderURL = resolvedClippings.url
        self.isUsingCustomClippingsBookmark = resolvedClippings.isCustomBookmark
        let resolvedDeepwell = bookmarkStore.resolveDeepwell()
        self.deepwellFolderURL = resolvedDeepwell?.url
        self.isUsingCustomDeepwellBookmark = resolvedDeepwell?.isCustomBookmark ?? false

        let limiter = RateLimiter()
        self.rateLimiter = limiter
        self.coverCache = CoverCache(rateLimiter: limiter)
        let openLibraryClient = OpenLibraryClient(rateLimiter: limiter)
        self.openLibraryClient = openLibraryClient
        let musicBrainzClient = MusicBrainzClient(rateLimiter: limiter)
        let podcastClient = PodcastClient(rateLimiter: limiter)
        var sources: [any MetadataSource] = [openLibraryClient, musicBrainzClient, podcastClient]
        let tmdb: TMDBClient?
        if let tmdbKey = Self.configuredTMDBAPIKey() {
            let client = TMDBClient(apiKey: tmdbKey, rateLimiter: limiter)
            self.tmdbClient = client
            tmdb = client
            sources.append(client)
        } else {
            self.tmdbClient = nil
            tmdb = nil
        }
        self.searchCoordinator = MetadataSearchCoordinator(sources: sources)
        self.linkResolver = LinkResolver(
            openLibrary: openLibraryClient,
            tmdb: tmdb,
            musicBrainz: musicBrainzClient,
            podcast: podcastClient,
            rateLimiter: limiter
        )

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
            Task { @MainActor in
                self?.refresh(triggerTMDBRefresh: true)
                self?.drainShareInbox()
            }
        }
        openLibrary()
    }

    private static func configuredTMDBAPIKey(bundle: Bundle = .main) -> String? {
        guard let raw = bundle.object(forInfoDictionaryKey: "TMDBAPIKey") as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != "$(TMDB_API_KEY)",
              trimmed != "your-tmdb-api-key" else {
            return nil
        }
        return trimmed
    }

    func openAddSheet() {
        activeAddSheet = .add
    }

    func openLookUpAgain(for stored: StoredItem) {
        activeAddSheet = .lookUpAgain(stored)
    }

    func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "cairn" {
            drainShareInbox()
            return
        }
        if ShareInbox.isHTTPURL(url) {
            enqueueSharedURL(url)
            drainShareInbox()
        }
    }

    func drainShareInbox() {
        guard case .ready = phase else { return }
        let payloads = ShareInbox(directory: SharedConfig.inboxDirectory).drain()
        for payload in payloads {
            enqueueSharedURL(payload.url)
        }
        presentNextSharedURLIfNeeded()
    }

    func presentNextSharedURLIfNeeded() {
        guard case .ready = phase,
              activeAddSheet == nil,
              !pendingSharedURLs.isEmpty else {
            return
        }
        let next = pendingSharedURLs.removeFirst()
        NSApplication.shared.activate(ignoringOtherApps: true)
        activeAddSheet = .sharedURL(next)
    }

    private func enqueueSharedURL(_ url: URL) {
        if case .sharedURL(let current) = activeAddSheet, current == url {
            return
        }
        guard !pendingSharedURLs.contains(url) else { return }
        pendingSharedURLs.append(url)
    }

    func openItem(id: UUID) {
        if phase == .opening {
            pendingOpenItemID = id
            return
        }
        guard let stored = item(for: id) else { return }
        switch stored.item.status {
        case .queued:
            selectedSection = .queue
            queuePath = [id]
        case .inProgress, .paused:
            selectedSection = .now
            nowPath = [id]
        case .done, .dropped:
            selectedSection = .lookBack
            lookBackPath = [id]
        }
    }

    func reconcileDeadlineReminders() {
        guard phase != .opening else { return }
        let items = snapshot.items.map(\.item)
        let pace = snapshot.config.pace
        let settings = snapshot.config.deadlineReminders
        let scheduler = deadlineScheduler
        Task {
            _ = try? await scheduler.reconcile(
                items: items,
                pace: pace,
                settings: settings
            )
        }
    }

    func openLibrary() {
        guard !opening else { return }
        opening = true
        let store = folderStore

        Task { @MainActor in
            defer { opening = false }
            let result: Result<(LibraryLocation, LibrarySnapshot, [(url: URL, list: ReviewList)]), Error> = await Task.detached {
                Result {
                    let loc = store.resolve()
                    let lib = LibraryStore(root: loc.url)
                    try lib.initializeIfNeeded()
                    let snap = try lib.loadAll()
                    let pending = (try? ReviewListStore(libraryRoot: loc.url).loadPendingLists()) ?? []
                    return (loc, snap, pending)
                }
            }.value

            switch result {
            case .failure(let error):
                errorMessage = "Could not open library: \(error.localizedDescription)"
            case .success(let (loc, snap, pending)):
                errorMessage = nil
                phase = .ready(loc)
                libraryStore = LibraryStore(root: loc.url)
                snapshot = snap
                pendingReviewLists = pending
                startWatcher(at: loc)
                loadClippings()
                loadDeepwell()
                drainShareInbox()
                reconcileDeadlineReminders()
                if firstRunGuide == nil, FirstRunGuide.shouldShow(for: snap.config) {
                    firstRunGuide = FirstRunGuide()
                }
                if let pendingID = pendingOpenItemID {
                    pendingOpenItemID = nil
                    openItem(id: pendingID)
                }
                Task { @MainActor [weak self] in
                    await self?.refreshStaleTMDBItems()
                }
            }
        }
    }

    func refresh(triggerTMDBRefresh: Bool = false) {
        guard let libraryStore else { return }
        let previousSiteLists = snapshot.config.siteLists
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            let result: Result<(LibrarySnapshot, [(url: URL, list: ReviewList)]), Error> = await Task.detached {
                Result {
                    let snap = try libraryStore.loadAll()
                    let pending = (try? ReviewListStore(libraryRoot: libraryStore.root).loadPendingLists()) ?? []
                    return (snap, pending)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .failure(let error):
                self.errorMessage = "Refresh failed: \(error.localizedDescription)"
            case .success(let (snap, pending)):
                self.snapshot = snap
                self.pendingReviewLists = pending
                if self.errorMessage?.hasPrefix("Refresh failed:") == true {
                    self.errorMessage = nil
                }
                if snap.config.siteLists != previousSiteLists {
                    self.loadClippings()
                    self.loadDeepwell()
                }
                self.reconcileDeadlineReminders()
                if triggerTMDBRefresh {
                    await self.refreshStaleTMDBItems()
                }
            }
        }
    }

    func refreshStaleTMDBItems() async {
        guard let libraryStore, let tmdbClient, !isRefreshingTMDB else { return }
        isRefreshingTMDB = true
        defer { isRefreshingTMDB = false }

        let today = CalendarDate.today()
        let staleItems = snapshot.items.filter { TMDBRefreshPolicy.needsRefresh(item: $0.item, asOf: today) }
        guard !staleItems.isEmpty else { return }

        var didUpdateAny = false
        for stored in staleItems {
            guard let tmdbID = stored.item.ids["tmdb"], !tmdbID.isEmpty else { continue }
            do {
                guard let candidate = try await tmdbClient.lookup(id: tmdbID, type: stored.item.type) else {
                    continue
                }
                if let coverURL = candidate.coverURL {
                    let cache = coverCache
                    Task { _ = try? await cache.refresh(for: coverURL) }
                }
                let current = snapshot.items.first(where: { $0.id == stored.id }) ?? stored
                let updatedItem = candidate.applyingMatch(to: current.item)
                let updatedDoc = ItemDocument(item: updatedItem, body: current.document.body)
                try libraryStore.updateItem(updatedDoc, at: current.url)
                if let index = snapshot.items.firstIndex(where: { $0.id == current.id }) {
                    snapshot.items[index] = StoredItem(
                        document: updatedDoc,
                        url: current.url,
                        relativePath: current.relativePath
                    )
                }
                didUpdateAny = true
            } catch {
                continue
            }
        }

        if didUpdateAny {
            refresh()
        }
    }

    func searchMetadata(query: String, typeFilter: ItemType? = nil) async throws -> MetadataSearchResult {
        try await searchCoordinator.search(query: query, typeFilter: typeFilter)
    }

    func resolveLink(_ url: URL) async throws -> LinkResolution {
        try await linkResolver.resolve(url: url, siteLists: snapshot.config.siteLists)
    }

    func addCourse(
        url: URL,
        title: String,
        imageURL: URL?,
        lessonsCount: Int?,
        action: AddAction = .queue(.bottom)
    ) async {
        let candidate = LookupCandidate.course(
            url: url,
            title: title,
            imageURL: imageURL,
            lessonsCount: lessonsCount
        )
        await addCandidate(candidate, action: action)
    }

    func addCandidate(_ candidate: LookupCandidate, action: AddAction = .queue(.bottom)) async {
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
            var item = hydrated.makeItem(added: .today())
            try applyAddAction(action, to: &item)
            try libraryStore.addItem(
                ItemDocument(item: item, body: ""),
                queuePosition: queuePosition(for: action)
            )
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

    func addItemByHand(
        type: ItemType,
        title: String,
        year: Int?,
        creator: String?,
        action: AddAction = .queue(.bottom)
    ) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let cleanCreator = creator?.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = Item(
            type: type,
            title: cleanTitle,
            creator: cleanCreator?.isEmpty == true ? nil : cleanCreator,
            year: year,
            added: .today()
        )
        do {
            try applyAddAction(action, to: &item)
            try libraryStore.addItem(
                ItemDocument(item: item, body: ""),
                queuePosition: queuePosition(for: action)
            )
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not add item: \(error.localizedDescription)"
        }
    }

    private func applyAddAction(_ action: AddAction, to item: inout Item) throws {
        switch action {
        case .queue:
            break
        case .startedToday(let format):
            try item.startAttempt(on: .today(), format: format)
        case .finishedOn(let date, let format):
            if item.type.supportsBoundedRun && item.boundedRun != true {
                item.boundedRun = true
            }
            try item.recordFinishedAttempt(on: .day(date), format: format)
        }
    }

    private func queuePosition(for action: AddAction) -> QueuePosition {
        switch action {
        case .queue(let placement):
            switch placement {
            case .top: return .top
            case .next: return .next
            case .bottom: return .bottom
            }
        case .startedToday, .finishedOn:
            return .bottom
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

    func setClippingsFolder(_ url: URL) {
        let tempAccess = url.startAccessingSecurityScopedResource()
        defer {
            if tempAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            try bookmarkStore.saveBookmark(for: url, key: .clippings)
            resetClippingsWatcherAndAccess()
            loadClippings()
        } catch {
            clippingsStatusMessage = "Could not save folder permission: \(error.localizedDescription)"
        }
    }

    func resetClippingsFolderToDefault() {
        bookmarkStore.clearBookmark(for: .clippings)
        resetClippingsWatcherAndAccess()
        loadClippings()
    }

    func setDeepwellFolder(_ url: URL) {
        let tempAccess = url.startAccessingSecurityScopedResource()
        defer {
            if tempAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            try bookmarkStore.saveBookmark(for: url, key: .deepwell)
            resetDeepwellWatcherAndAccess()
            loadDeepwell()
        } catch {
            deepwellStatusMessage = "Could not save folder permission: \(error.localizedDescription)"
        }
    }

    func clearDeepwellFolder() {
        deepwellReloadTask?.cancel()
        bookmarkStore.clearBookmark(for: .deepwell)
        resetDeepwellWatcherAndAccess()
        deepwellFolderURL = nil
        isUsingCustomDeepwellBookmark = false
        deepwellStatusMessage = nil
        deepwellPieces = []
        pieces = PieceMerger.merge(clippingsPieces, deepwellPieces)
    }

    func updateSiteLists(_ siteLists: SiteLists) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        var updatedConfig = snapshot.config
        updatedConfig.siteLists = siteLists
        do {
            try libraryStore.configStore.save(updatedConfig)
            snapshot.config = updatedConfig
            errorMessage = nil
            loadClippings()
            loadDeepwell()
        } catch {
            errorMessage = "Could not save site lists: \(error.localizedDescription)"
        }
    }

    func loadClippings() {
        clippingsReloadTask?.cancel()
        let resolved = bookmarkStore.resolveClippings()
        clippingsFolderURL = resolved.url
        isUsingCustomClippingsBookmark = resolved.isCustomBookmark

        if watchedClippingsURL != resolved.url {
            resetClippingsWatcherAndAccess()
            clippingsAccess = resolved.startAccessing()
            watchedClippingsURL = resolved.url
            startClippingsWatcher(at: resolved.url)
        }

        let siteLists = snapshot.config.siteLists
        clippingsReloadTask = Task { @MainActor [weak self] in
            let result: Result<[Piece], Error> = await Task.detached {
                Result { try ClippingsReader.readAll(in: resolved.url, siteLists: siteLists) }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let loaded):
                self.clippingsPieces = loaded
                self.clippingsStatusMessage = nil
            case .failure(let error as CocoaError) where error.code == .fileReadNoPermission:
                self.clippingsPieces = []
                self.clippingsStatusMessage = "Choose the Clippings folder in Settings to grant read access."
            case .failure(let error as CocoaError) where error.code == .fileReadNoSuchFile:
                self.clippingsPieces = []
                self.clippingsStatusMessage = "Folder not found: \(resolved.url.path)"
            case .failure(let error):
                self.clippingsPieces = []
                self.clippingsStatusMessage = "Could not read Clippings: \(error.localizedDescription)"
            }
            self.pieces = PieceMerger.merge(self.clippingsPieces, self.deepwellPieces)
        }
    }

    func loadDeepwell() {
        deepwellReloadTask?.cancel()
        guard let resolved = bookmarkStore.resolveDeepwell() else {
            resetDeepwellWatcherAndAccess()
            deepwellFolderURL = nil
            isUsingCustomDeepwellBookmark = false
            deepwellStatusMessage = nil
            deepwellPieces = []
            pieces = PieceMerger.merge(clippingsPieces, deepwellPieces)
            return
        }

        deepwellFolderURL = resolved.url
        isUsingCustomDeepwellBookmark = resolved.isCustomBookmark

        if watchedDeepwellURL != resolved.url {
            resetDeepwellWatcherAndAccess()
            deepwellAccess = resolved.startAccessing()
            watchedDeepwellURL = resolved.url
            startDeepwellWatcher(at: resolved.url)
        }

        let siteLists = snapshot.config.siteLists
        deepwellReloadTask = Task { @MainActor [weak self] in
            let result: Result<[Piece], Error> = await Task.detached {
                Result { try DeepwellReader.readAll(in: resolved.url, siteLists: siteLists) }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let loaded):
                self.deepwellPieces = loaded
                self.deepwellStatusMessage = nil
            case .failure(let error as CocoaError) where error.code == .fileReadNoPermission:
                self.deepwellPieces = []
                self.deepwellStatusMessage = "Choose Deepwell's library folder in Settings to grant read access."
            case .failure(let error as CocoaError) where error.code == .fileReadNoSuchFile:
                self.deepwellPieces = []
                self.deepwellStatusMessage = "Folder not found: \(resolved.url.path)"
            case .failure(let error):
                self.deepwellPieces = []
                self.deepwellStatusMessage = "Could not read Deepwell library: \(error.localizedDescription)"
            }
            self.pieces = PieceMerger.merge(self.clippingsPieces, self.deepwellPieces)
        }
    }

    private func resetClippingsWatcherAndAccess() {
        clippingsWatcher?.stop()
        clippingsWatcher = nil
        clippingsAccess?.stop()
        clippingsAccess = nil
        watchedClippingsURL = nil
    }

    private func startClippingsWatcher(at url: URL) {
        clippingsWatcher?.stop()
        clippingsWatcher = DebouncedFolderWatcher(url: url) { [weak self] in
            Task { @MainActor in self?.loadClippings() }
        }
    }

    private func resetDeepwellWatcherAndAccess() {
        deepwellWatcher?.stop()
        deepwellWatcher = nil
        deepwellAccess?.stop()
        deepwellAccess = nil
        watchedDeepwellURL = nil
    }

    private func startDeepwellWatcher(at url: URL) {
        deepwellWatcher?.stop()
        deepwellWatcher = DebouncedFolderWatcher(url: url) { [weak self] in
            Task { @MainActor in self?.loadDeepwell() }
        }
    }

    // MARK: - First Run

    func completeFirstRunStep() {
        updateFirstRunGuide { $0.complete() }
    }

    func skipFirstRunStep() {
        updateFirstRunGuide { $0.skip() }
    }

    func dismissFirstRun() {
        updateFirstRunGuide { $0.dismiss() }
    }

    private func updateFirstRunGuide(_ change: (inout FirstRunGuide) -> Void) {
        guard var guide = firstRunGuide else { return }
        change(&guide)
        guard guide.isFinished else {
            firstRunGuide = guide
            return
        }
        firstRunGuide = nil
        if let libraryStore {
            var updatedConfig = snapshot.config
            guide.record(in: &updatedConfig)
            do {
                try libraryStore.configStore.save(updatedConfig)
                snapshot.config = updatedConfig
            } catch {
                errorMessage = "Could not save first-run progress: \(error.localizedDescription)"
            }
        }
    }

    /// Called once the first-run sheet has gone: shows the review list an import during the guide left waiting.
    func firstRunDidClose() {
        if !pendingReviewLists.isEmpty, activeReviewSheet == nil {
            openPendingReviewList()
        }
    }

    // MARK: - Goodreads Import & Review List

    /// Asks for a Goodreads CSV and starts importing it; returns whether a file was chosen.
    @discardableResult
    func promptAndImportGoodreadsCSV() -> Bool {
        guard !isImporting else { return false }
        let panel = NSOpenPanel()
        panel.title = "Import Goodreads Library CSV"
        panel.message = "Choose a Goodreads library export (.csv) file."
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let url = panel.url else { return false }
        Task {
            await importGoodreadsCSV(from: url)
        }
        return true
    }

    func importGoodreadsCSV(from url: URL) async {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        guard !isImporting else { return }

        let importer = GoodreadsImporter(
            libraryStore: libraryStore,
            bookLookup: openLibraryClient
        )
        await runImport(serviceName: "Goodreads", libraryRoot: libraryStore.root) { onProgress in
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            return try await importer.importFile(at: url, onProgress: onProgress)
        }
    }

    // MARK: - IMDb Import

    /// Asks for IMDb CSVs and starts importing them; returns whether anything was chosen.
    @discardableResult
    func promptAndImportIMDbCSVs() -> Bool {
        guard !isImporting else { return false }
        let panel = NSOpenPanel()
        panel.title = "Import IMDb CSVs"
        panel.message = "Choose your IMDb watchlist, ratings and check-ins CSVs (any you have), or the folder that holds them."
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return false }
        let urls = panel.urls
        Task {
            await importIMDbCSVs(from: urls)
        }
        return true
    }

    func importIMDbCSVs(from urls: [URL]) async {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        guard !isImporting else { return }
        guard let tmdbClient else {
            errorMessage = "IMDb import needs a TMDB API key to match titles."
            return
        }

        let export: IMDbExport
        do {
            let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
            let files = try IMDbExport.readFiles(from: urls)
            var choices: [URL: IMDbFileKind] = [:]
            for file in files where file.classification == .ambiguous {
                if let kind = askWatchlistOrCheckins(for: file.url) {
                    choices[file.url] = kind
                }
            }
            export = try IMDbExport(files: files, choices: choices)
        } catch {
            errorMessage = "IMDb import failed: \(error.localizedDescription)"
            return
        }

        let importer = IMDbImporter(libraryStore: libraryStore, tmdbClient: tmdbClient)
        await runImport(serviceName: "IMDb", libraryRoot: libraryStore.root) { onProgress in
            try await importer.importExport(export, onProgress: onProgress)
        }
    }

    /// IMDb's watchlist and check-ins exports share a header, so a file with IMDb's random name needs the owner to say which.
    private func askWatchlistOrCheckins(for url: URL) -> IMDbFileKind? {
        let alert = NSAlert()
        alert.messageText = "Is this your Watchlist or your Check-ins?"
        alert.informativeText = "\(url.lastPathComponent) could be either IMDb export."
        alert.addButton(withTitle: "Watchlist")
        alert.addButton(withTitle: "Check-ins")
        alert.addButton(withTitle: "Skip File")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .watchlist
        case .alertSecondButtonReturn: return .checkins
        default: return nil
        }
    }

    /// Runs one import off the main actor, shows its progress, then opens the review list if rows wait there.
    private func runImport(
        serviceName: String,
        libraryRoot: URL,
        operation: @escaping @Sendable (@escaping @Sendable (ImportProgress) -> Void) async throws -> ImportReport
    ) async {
        isImporting = true
        importingServiceName = serviceName
        importProgress = nil
        errorMessage = nil

        let onProgress: @Sendable (ImportProgress) -> Void = { [weak self] progress in
            Task { @MainActor in
                self?.importProgress = progress
            }
        }

        let result: Result<ImportReport, Error> = await Task.detached {
            do {
                return .success(try await operation(onProgress))
            } catch {
                return .failure(error)
            }
        }.value

        isImporting = false
        importingServiceName = nil
        importProgress = nil

        switch result {
        case .success(let report):
            lastImportReport = report
            reloadPendingReviewLists(root: libraryRoot)
            refresh()

            // While the first-run guide is up, the review list waits until it closes.
            if let reviewURL = report.reviewListURL, firstRunGuide == nil {
                activeReviewSheet = ReviewListSheet(url: reviewURL)
            }
        case .failure(let error):
            errorMessage = "\(serviceName) import failed: \(error.localizedDescription)"
        }
    }

    /// Which import service wrote the review list at `url`, such as "goodreads" or "imdb".
    func reviewService(for url: URL) -> String {
        if let list = pendingReviewLists.first(where: { $0.url == url })?.list {
            return list.service
        }
        return url.lastPathComponent.hasPrefix("\(IMDbImporter.serviceName)-")
            ? IMDbImporter.serviceName
            : GoodreadsImporter.serviceName
    }

    private func imdbImporter(_ libraryStore: LibraryStore) -> IMDbImporter {
        IMDbImporter(libraryStore: libraryStore, tmdbClient: tmdbClient)
    }

    func openPendingReviewList(at url: URL? = nil) {
        if let url {
            activeReviewSheet = ReviewListSheet(url: url)
        } else if let first = pendingReviewLists.first {
            activeReviewSheet = ReviewListSheet(url: first.url)
        }
    }

    func searchBooksForImportReview(query: String) async throws -> [LookupCandidate] {
        try await openLibraryClient.search(query: query)
    }

    /// Searches the metadata source that fits the review list: Open Library for Goodreads, TMDB for IMDb.
    func searchForImportReview(query: String, in reviewListURL: URL) async throws -> [LookupCandidate] {
        if reviewService(for: reviewListURL) == IMDbImporter.serviceName {
            return try await tmdbClient?.search(query: query) ?? []
        }
        return try await searchBooksForImportReview(query: query)
    }

    func resolveReviewRowWithMatch(
        _ row: ReviewRow,
        candidate: LookupCandidate,
        in reviewListURL: URL
    ) async {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            if reviewService(for: reviewListURL) == IMDbImporter.serviceName {
                _ = try await imdbImporter(libraryStore).resolveRowWithMatch(row, candidate: candidate, in: reviewListURL)
            } else {
                let importer = GoodreadsImporter(
                    libraryStore: libraryStore,
                    bookLookup: openLibraryClient
                )
                _ = try await importer.resolveRowWithMatch(row, candidate: candidate, in: reviewListURL)
            }
            if let coverURL = candidate.coverURL {
                let cache = coverCache
                Task { _ = try? await cache.data(for: coverURL) }
            }
            reloadPendingReviewLists(root: libraryStore.root)
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not resolve review item: \(error.localizedDescription)"
        }
    }

    /// Enters a review row by hand. `length` is pages for a book, minutes for a film and episodes for a series.
    func resolveReviewRowByHand(
        _ row: ReviewRow,
        type: ItemType,
        title: String,
        creator: String?,
        year: Int?,
        length: Int?,
        in reviewListURL: URL
    ) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            if reviewService(for: reviewListURL) == IMDbImporter.serviceName {
                _ = try imdbImporter(libraryStore).resolveRowByHand(
                    row,
                    type: type,
                    title: title,
                    creator: creator,
                    year: year,
                    lengthValue: length,
                    in: reviewListURL
                )
            } else {
                let importer = GoodreadsImporter(
                    libraryStore: libraryStore,
                    bookLookup: openLibraryClient
                )
                _ = try importer.resolveRowByHand(
                    row,
                    title: title,
                    creator: creator,
                    year: year,
                    pages: length,
                    in: reviewListURL
                )
            }
            reloadPendingReviewLists(root: libraryStore.root)
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not add item by hand: \(error.localizedDescription)"
        }
    }

    func skipReviewRow(_ row: ReviewRow, in reviewListURL: URL) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            // Skipping only marks the row in its review list, so either importer can do it.
            _ = try ReviewListStore(libraryRoot: libraryStore.root)
                .updateRowStatus(rowKey: row.rowKey, status: .skipped, in: reviewListURL)
            reloadPendingReviewLists(root: libraryStore.root)
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not skip review item: \(error.localizedDescription)"
        }
    }

    private func reloadPendingReviewLists(root: URL) {
        pendingReviewLists = (try? ReviewListStore(libraryRoot: root).loadPendingLists()) ?? []
    }
    func startAttempt(
        for stored: StoredItem,
        format: AttemptFormat? = nil,
        on date: CalendarDate = .today()
    ) {
        mutate(stored) { item in
            try item.startAttempt(on: date, format: format)
        }
    }

    func pauseAttempt(for stored: StoredItem) {
        mutate(stored) { item in
            try item.pause()
        }
    }

    func resumeAttempt(for stored: StoredItem) {
        mutate(stored) { item in
            try item.resume()
        }
    }

    func logProgress(_ progress: AttemptProgress, for stored: StoredItem) {
        mutate(stored) { item in
            try item.logProgress(progress)
        }
    }

    func addSeasonFinish(season: Int, on date: CalendarDate = .today(), for stored: StoredItem) {
        mutate(stored) { item in
            try item.addSeasonFinish(season: season, on: .day(date))
        }
    }

    func finishAttempt(for stored: StoredItem, on date: CalendarDate = .today()) {
        mutate(stored) { item in
            try item.finish(on: .day(date))
        }
    }

    func dropAttempt(for stored: StoredItem, on date: CalendarDate = .today()) {
        mutate(stored) { item in
            try item.drop(on: .day(date))
        }
    }

    func rate(stars: Int, for stored: StoredItem) {
        mutate(stored) { item in
            try item.rate(stars: stars)
        }
    }

    func setBoundedRun(_ bounded: Bool, for stored: StoredItem) {
        mutate(stored) { item in
            item.boundedRun = bounded
        }
    }

    func setDeadline(date: CalendarDate, note: String?, for stored: StoredItem) {
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = trimmedNote?.isEmpty == false ? trimmedNote : nil
        mutate(stored) { item in
            item.deadline = Deadline(date: date, note: normalizedNote)
        }
    }

    func clearDeadline(for stored: StoredItem) {
        mutate(stored) { item in
            item.deadline = nil
        }
    }

    func keepMissedDeadline(for stored: StoredItem) {
        mutate(stored) { item in
            DeadlineEngine.keepMissedDeadline(&item)
        }
    }

    func updateMissedDeadline(for stored: StoredItem, to newDate: CalendarDate) {
        mutate(stored) { item in
            DeadlineEngine.updateDeadline(&item, to: newDate)
        }
    }

    func dropMissedDeadline(for stored: StoredItem, on date: CalendarDate = .today()) {
        mutate(stored) { item in
            try DeadlineEngine.dropMissedDeadline(&item, on: date)
        }
    }

    func updatePace(_ pace: PaceSettings) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        let sanitized = PaceSettings(
            pagesPerDay: max(1, pace.pagesPerDay),
            episodesPerDay: max(1, pace.episodesPerDay),
            lessonsPerTwoDays: max(1, pace.lessonsPerTwoDays)
        )
        guard sanitized != snapshot.config.pace else { return }
        var updatedConfig = snapshot.config
        updatedConfig.pace = sanitized
        do {
            try libraryStore.configStore.save(updatedConfig)
            snapshot.config = updatedConfig
            errorMessage = nil
            reconcileDeadlineReminders()
        } catch {
            errorMessage = "Could not save pace settings: \(error.localizedDescription)"
        }
    }

    func updateDeadlineReminders(_ settings: DeadlineReminderSettings) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        let parsed = DeadlineReminderScheduler.parseTime(settings.time)
        let sanitized = DeadlineReminderSettings(
            enabled: settings.enabled,
            time: DeadlineReminderScheduler.formatTime(hour: parsed.hour, minute: parsed.minute)
        )
        guard sanitized != snapshot.config.deadlineReminders else { return }
        var updatedConfig = snapshot.config
        updatedConfig.deadlineReminders = sanitized
        do {
            try libraryStore.configStore.save(updatedConfig)
            snapshot.config = updatedConfig
            errorMessage = nil
            reconcileDeadlineReminders()
        } catch {
            errorMessage = "Could not save deadline reminder settings: \(error.localizedDescription)"
        }
    }

    func queueAgain(for stored: StoredItem, placement: QueuePlacement) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            let updated = try libraryStore.mutateItem(stored) { item in
                try item.queueAgain()
            }
            if let index = snapshot.items.firstIndex(where: { $0.id == updated.id }) {
                snapshot.items[index] = updated
            }
            let reconciled = QueueEngine.reconcile(
                items: snapshot.items.map(\.item),
                queueOrder: snapshot.queueOrder
            )
            let newOrder = QueueEngine.insert(updated.id, into: reconciled, at: placement)
            try libraryStore.queueStore.save(newOrder)
            snapshot.queueOrder = newOrder
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not queue item again: \(error.localizedDescription)"
        }
    }

    func moveQueueItems(
        fromOffsets: IndexSet,
        toOffset: Int,
        visibleIDs: [UUID],
        undoManager: UndoManager?
    ) {
        let previousOrder = QueueEngine.reconcile(
            items: snapshot.items.map(\.item),
            queueOrder: snapshot.queueOrder
        )
        let newOrder = QueueEngine.move(
            fromOffsets: fromOffsets,
            toOffset: toOffset,
            in: previousOrder,
            visibleIDs: visibleIDs
        )
        guard newOrder != previousOrder else { return }
        applyQueueOrder(
            newOrder,
            previousOrder: previousOrder,
            actionName: "Reorder Queue",
            undoManager: undoManager
        )
    }

    func moveQueueItem(
        _ id: UUID,
        to placement: QueuePlacement,
        undoManager: UndoManager?
    ) {
        let previousOrder = QueueEngine.reconcile(
            items: snapshot.items.map(\.item),
            queueOrder: snapshot.queueOrder
        )
        let newOrder = QueueEngine.insert(id, into: previousOrder, at: placement)
        guard newOrder != previousOrder else { return }
        applyQueueOrder(
            newOrder,
            previousOrder: previousOrder,
            actionName: "Move Queue Item",
            undoManager: undoManager
        )
    }

    private func applyQueueOrder(
        _ targetOrder: [UUID],
        previousOrder: [UUID],
        actionName: String,
        undoManager: UndoManager?
    ) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        let reconciledTarget = QueueEngine.reconcile(
            items: snapshot.items.map(\.item),
            queueOrder: targetOrder
        )
        do {
            try libraryStore.queueStore.save(reconciledTarget)
            snapshot.queueOrder = reconciledTarget
            errorMessage = nil

            undoManager?.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.applyQueueOrder(
                        previousOrder,
                        previousOrder: reconciledTarget,
                        actionName: actionName,
                        undoManager: undoManager
                    )
                }
            }
            undoManager?.setActionName(actionName)
        } catch {
            errorMessage = "Could not update queue order: \(error.localizedDescription)"
        }
    }

    private func mutate(_ stored: StoredItem, transform: (inout Item) throws -> Void) {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return
        }
        do {
            let updated = try libraryStore.mutateItem(stored, transform: transform)
            if let index = snapshot.items.firstIndex(where: { $0.id == updated.id }) {
                snapshot.items[index] = updated
            }
            if updated.item.status != .queued {
                snapshot.queueOrder.removeAll { $0 == updated.id }
            }
            errorMessage = nil
            reconcileDeadlineReminders()
            refresh()
        } catch {
            errorMessage = error.localizedDescription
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
