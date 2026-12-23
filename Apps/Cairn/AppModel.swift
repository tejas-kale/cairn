import AppKit
import Foundation
import Observation
import ServiceManagement
import UniformTypeIdentifiers
import CairnModel
import CairnLibrary
import CairnQueue
import CairnNotifications
import CairnMetadata
import CairnPieces
import CairnImport
import CairnSessions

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

/// What happened when the Add Item sheet asked for an item to be saved.
enum AddOutcome: Equatable {
    case added
    case alreadyInLibrary(UUID)
    case failed(String)
}

struct BackfillProgress: Equatable {
    var processed: Int
    var total: Int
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
    private(set) var snapshot = LibrarySnapshot(items: [], queueOrder: [], config: .default) {
        didSet { cachedDuplicateIndex = nil }
    }
    @ObservationIgnored private var cachedDuplicateIndex: DuplicateIndex?
    /// Pieces from Clippings and Deepwell, merged (spec §8).
    private(set) var pieces: [Piece] = []
    /// Set in `init`, once `self` can be captured.
    private(set) var clippings: PieceFolderSource!
    private(set) var deepwell: PieceFolderSource!
    private(set) var errorMessage: String?
    /// Set after the final episode of a bounded run is logged; the main window asks "Finish the series?".
    var seriesFinishOffer: SeriesFinishOffer?
    var selectedSection: SidebarSection = .queue
    var queuePath: [UUID] = []
    var nowPath: [UUID] = []
    var lookBackPath: [UUID] = []
    var activeAddSheet: AddSheetMode?
    var librarySearchText = ""
    var showingMoodSheet = false
    /// Set while summaries and genres are being fetched for existing items.
    private(set) var backfillProgress: BackfillProgress?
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
    private var identityObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var opening = false
    private var isRefreshingTMDB = false
    private var reloadTask: Task<Void, Never>?
    private var pendingSharedURLs: [URL] = []
    private let deadlineScheduler: DeadlineReminderScheduler
    let sessions = SessionsModel()
    private var pendingOpenItemID: UUID?
    private var pendingPushDeadlineItemIDs: [UUID] = []
    private var pendingAddSessionItemIDs: [UUID] = []
    private let devicePreferences: UserDefaults

    /// Device preference key for "Also notify on this Mac" (spec-v2 §8). Off by default: the iPhone sends.
    static let alsoNotifyOnThisMacKey = "alsoNotifyOnThisMac"

    /// Device preference key for "Show Today in the menu bar" (spec-v2 §8). On by default.
    /// Before the Settings redesign this key also meant "Open at login" (see `OpenAtLoginPreference`).
    static let showTodayInMenuBarKey = OpenAtLoginPreference.legacyShowTodayKey

    /// Device preference key for the items the launch backfill has already looked up, or the user has edited.
    private static let backfillTriedKey = "metadataBackfillTriedItemIDs"

    /// The menu bar Today view (spec-v2 §5), rebuilt when the library or the calendar changes.
    private(set) var today = TodaySnapshot.empty
    private var todayTask: Task<Void, Never>?

    /// Whether Cairn shows Today in the menu bar.
    var showTodayInMenuBar: Bool {
        didSet {
            guard showTodayInMenuBar != oldValue else { return }
            devicePreferences.set(showTodayInMenuBar, forKey: Self.showTodayInMenuBarKey)
        }
    }

    /// Whether Cairn opens at login.
    var openAtLogin: Bool {
        didSet {
            guard openAtLogin != oldValue else { return }
            OpenAtLoginPreference.save(openAtLogin, to: devicePreferences)
            updateLoginItem()
        }
    }

    /// Registers or removes the login item to match the setting.
    func updateLoginItem() {
        let service = SMAppService.mainApp
        do {
            if openAtLogin {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled {
                try service.unregister()
            }
        } catch {
            errorMessage = "Could not change Open at login: \(error.localizedDescription)"
        }
    }

    /// Rebuilds the Today snapshot from the library and the calendar.
    func refreshToday() {
        guard phase != .opening else { return }
        let items = snapshot.items.map(\.item)
        let pace = snapshot.config.pace
        let fallback = sessions.usualTimeFallback(in: snapshot.config)
        let sessions = sessions
        todayTask?.cancel()
        todayTask = Task { @MainActor [weak self] in
            let built = await sessions.todaySnapshot(items: items, pace: pace, usualTimeFallback: fallback)
            guard !Task.isCancelled else { return }
            self?.today = built
        }
    }

    /// Whether this Mac sends Cairn's notifications as well as the iPhone (spec-v2 §3).
    var alsoNotifyOnThisMac: Bool {
        didSet {
            guard alsoNotifyOnThisMac != oldValue else { return }
            devicePreferences.set(alsoNotifyOnThisMac, forKey: Self.alsoNotifyOnThisMacKey)
            reconcileDeadlineReminders()
        }
    }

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

    /// Items matching the library search box (title, creator, year, tags, reason added, type).
    var librarySearchResults: [StoredItem] {
        let query = librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return snapshot.items
            .filter { $0.item.matches(searchQuery: query) }
            .sorted { $0.item.title.localizedStandardCompare($1.item.title) == .orderedAscending }
    }

    /// Opens an item from search results in its own section, closing the search.
    func openSearchResult(id: UUID) {
        librarySearchText = ""
        openItem(id: id)
    }

    func item(for id: UUID) -> StoredItem? {
        snapshot.items.first { $0.id == id }
    }

    init(
        deadlineScheduler: DeadlineReminderScheduler = DeadlineReminderScheduler(
            behindAlertState: UserDefaultsBehindAlertStateStore()
        ),
        devicePreferences: UserDefaults = .standard
    ) {
        self.deadlineScheduler = deadlineScheduler
        self.devicePreferences = devicePreferences
        self.alsoNotifyOnThisMac = devicePreferences.bool(forKey: Self.alsoNotifyOnThisMacKey)
        self.showTodayInMenuBar = devicePreferences.object(forKey: Self.showTodayInMenuBarKey) as? Bool ?? true
        self.openAtLogin = OpenAtLoginPreference.load(from: devicePreferences)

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

        clippings = makePieceFolderSource(PieceFolderSource.Kind(
            bookmarkKey: .clippings,
            read: { try ClippingsReader.readAll(in: $0, siteLists: $1) },
            noPermissionMessage: "Choose the Clippings folder in Settings to grant read access.",
            readFailurePrefix: "Could not read Clippings"
        ))
        deepwell = makePieceFolderSource(PieceFolderSource.Kind(
            bookmarkKey: .deepwell,
            read: { try DeepwellReader.readAll(in: $0, siteLists: $1) },
            noPermissionMessage: "Choose Deepwell's library folder in Settings to grant read access.",
            readFailurePrefix: "Could not read Deepwell library"
        ))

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
        let behindAlerts = snapshot.config.behindAlerts
        // The iPhone sends Cairn's notifications; this Mac sends them only when the owner asks (spec-v2 §3).
        let deviceSends = alsoNotifyOnThisMac
        let scheduler = deadlineScheduler
        Task {
            _ = try? await scheduler.reconcile(
                items: items,
                pace: pace,
                settings: settings,
                behindAlerts: behindAlerts,
                deviceSends: deviceSends
            )
        }
    }

    /// Behind alert › Push Deadline: moves the deadline to the projected finish + 3 days (spec-v2 §3),
    /// without opening a window. Waits for the library if it is still opening.
    func pushDeadlineFromBehindAlert(itemID: UUID, today: CalendarDate = .today()) {
        guard phase != .opening, libraryStore != nil else {
            pendingPushDeadlineItemIDs.append(itemID)
            return
        }
        guard let stored = item(for: itemID), let deadline = stored.item.deadline else { return }
        let status = DeadlineEngine.behindStatus(for: stored.item, pace: snapshot.config.pace, today: today)
        guard status.state != .none else { return }
        setDeadline(date: status.pushToDate, note: deadline.note, for: stored)
    }

    /// Behind alert › Add Session: books the next free evening at the usual time and default length
    /// (spec-v2 §3), without opening a window. Waits for the library if it is still opening.
    func addSessionFromBehindAlert(itemID: UUID) {
        guard phase != .opening, libraryStore != nil else {
            pendingAddSessionItemIDs.append(itemID)
            return
        }
        guard let item = item(for: itemID)?.item else { return }
        let config = snapshot.config
        let sessions = sessions
        Task { @MainActor [weak self] in
            do {
                try await sessions.bookNextFreeEvening(
                    for: item,
                    lengthMinutes: config.sessions.defaultLengthMinutes,
                    usualTimeFallback: sessions.usualTimeFallback(in: config)
                )
            } catch {
                self?.errorMessage = "Could not add a session for \(item.title): \(error.localizedDescription)"
            }
        }
    }

    func updateBehindAlerts(_ enabled: Bool) {
        guard let libraryStore = openLibraryStore() else { return }
        guard enabled != snapshot.config.behindAlerts else { return }
        guard saveConfig(
            in: libraryStore,
            failureMessage: "Could not save behind alert settings",
            { $0.behindAlerts = enabled }
        ) else {
            return
        }
        errorMessage = nil
        reconcileDeadlineReminders()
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
                loadPieceFolders()
                drainShareInbox()
                reconcileDeadlineReminders()
                refreshToday()
                sessions.onCalendarChange = { [weak self] in self?.refreshToday() }
                if firstRunGuide == nil, FirstRunGuide.shouldShow(for: snap.config) {
                    firstRunGuide = FirstRunGuide()
                }
                if let pendingID = pendingOpenItemID {
                    pendingOpenItemID = nil
                    openItem(id: pendingID)
                }
                let pendingPushes = pendingPushDeadlineItemIDs
                pendingPushDeadlineItemIDs = []
                for itemID in pendingPushes {
                    pushDeadlineFromBehindAlert(itemID: itemID)
                }
                let pendingAdds = pendingAddSessionItemIDs
                pendingAddSessionItemIDs = []
                for itemID in pendingAdds {
                    addSessionFromBehindAlert(itemID: itemID)
                }
                Task { @MainActor [weak self] in
                    await self?.refreshStaleTMDBItems()
                    await self?.backfillMetadata(retryingTried: false)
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
                    self.loadPieceFolders()
                }
                self.reconcileDeadlineReminders()
                self.refreshToday()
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

    // MARK: - Summary and Genre Backfill

    var itemsMissingDetails: [StoredItem] {
        snapshot.items.filter { MetadataBackfill.needsBackfill($0.item) }
    }

    /// Fetches missing summaries and genres one item at a time, at each source's rate limit.
    /// On launch, items a source had nothing for, or whose text the user edited, are skipped;
    /// the Settings button tries every item again.
    func backfillMetadata(retryingTried: Bool) async {
        guard let libraryStore, backfillProgress == nil else { return }
        let tried = Set(devicePreferences.stringArray(forKey: Self.backfillTriedKey) ?? [])
        let pending = itemsMissingDetails.filter { stored in
            (retryingTried || !tried.contains(stored.id.uuidString))
                && (tmdbClient != nil || (stored.item.type != .film && stored.item.type != .series))
        }
        guard !pending.isEmpty else { return }

        backfillProgress = BackfillProgress(processed: 0, total: pending.count)
        defer { backfillProgress = nil }
        var didUpdateAny = false
        var failuresInARow: [ItemType: Int] = [:]

        for (index, stored) in pending.enumerated() {
            // Stop if the library moved. Give up on a type after several failures in a row: its source is unreachable.
            guard self.libraryStore?.root == libraryStore.root else { break }
            let type = stored.item.type
            guard failuresInARow[type, default: 0] < 5 else { continue }
            do {
                // Courses and podcasts live on any host, and most have no interval of their own in the rate limiter.
                if type == .course || type == .podcast {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                let details = try await details(for: stored.item) ?? MetadataDetails()
                failuresInARow[type] = 0
                // Starts from the file as it is now. Nil means its match changed during the lookup, so these details are stale.
                if let updated = try libraryStore.updateLatest(stored, transform: {
                    $0 = MetadataBackfill.fill($0, with: details)
                }) {
                    replaceInSnapshot(updated)
                    didUpdateAny = true
                    markBackfillTried(stored.id)
                }
            } catch {
                failuresInARow[type, default: 0] += 1
            }
            backfillProgress?.processed = index + 1
        }
        if didUpdateAny { refresh() }
    }

    private func details(for item: Item) async throws -> MetadataDetails? {
        if item.type == .course {
            guard let link = item.link else { return nil }
            // A page that cannot be read counts as a failure, so it is tried again on the next launch.
            guard let details = await linkResolver.pageDetails(at: link) else { throw URLError(.cannotLoadFromNetwork) }
            return details
        }
        return try await searchCoordinator.details(type: item.type, ids: item.ids)
    }

    private func markBackfillTried(_ id: UUID) {
        var tried = Set(devicePreferences.stringArray(forKey: Self.backfillTriedKey) ?? [])
        tried.insert(id.uuidString)
        devicePreferences.set(tried.sorted(), forKey: Self.backfillTriedKey)
    }

    private func replaceInSnapshot(_ stored: StoredItem) {
        if let index = snapshot.items.firstIndex(where: { $0.id == stored.id }) {
            snapshot.items[index] = stored
        }
    }

    /// Saves a hand-edited summary and genre list. Empty text clears the field.
    func setSummary(_ summary: String, genres: [String], for stored: StoredItem) {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = mutate(stored) { item in
            item.summary = trimmed.isEmpty ? nil : trimmed
            item.genres = genres
        }
        // A field cleared on purpose must stay empty after the next launch.
        if saved { markBackfillTried(stored.id) }
    }

    // MARK: - Pick for Me

    func moodPool(type: ItemType?, excluding excluded: Set<UUID>) -> [Item] {
        MoodRanker.pool(
            from: snapshot.items.map(\.item),
            queueOrder: snapshot.queueOrder,
            type: type,
            excluding: excluded
        )
    }

    // MARK: - Adding

    /// Works already in the library, rebuilt only after the library changes.
    var duplicateIndex: DuplicateIndex {
        let items = snapshot.items
        if let cachedDuplicateIndex { return cachedDuplicateIndex }
        let index = DuplicateIndex(items: items.lazy.map(\.item))
        cachedDuplicateIndex = index
        return index
    }

    /// The library item that `candidate` would duplicate, if any.
    func existingItem(for candidate: MatchCandidate) -> StoredItem? {
        duplicateIndex.existingID(for: candidate.makeItem()).flatMap(item(for:))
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
        summary: String?,
        action: AddAction = .queue(.bottom)
    ) async -> AddOutcome {
        let candidate = MatchCandidate.course(
            url: url,
            title: title,
            imageURL: imageURL,
            lessonsCount: lessonsCount,
            summary: summary
        )
        return await addCandidate(candidate, action: action)
    }

    func addCandidate(_ candidate: MatchCandidate, action: AddAction = .queue(.bottom)) async -> AddOutcome {
        if let existing = existingItem(for: candidate) { return .alreadyInLibrary(existing.id) }
        do {
            let ready = try await searchCoordinator.prepareForAdding(candidate)
            let outcome = await saveNewItem(ready.makeItem(added: .today()), action: action)
            if outcome == .added { prefetchCover(ready.coverURL) }
            return outcome
        } catch {
            return addFailed(error)
        }
    }

    /// Writes a new item unless the work is already in the library. The library is read again first, because iCloud
    /// may have brought in an item since the snapshot was loaded. After that read there is no suspension before the
    /// write, and the snapshot holds items added meanwhile, so two adds finishing together cannot both save one work.
    private func saveNewItem(_ newItem: Item, action: AddAction) async -> AddOutcome {
        guard let libraryStore = openLibraryStore() else {
            return .failed(errorMessage ?? "The library is still opening.")
        }
        var item = newItem
        do {
            try applyAddAction(action, to: &item)
            let onDisk = try await Task.detached { try libraryStore.loadAll().items }.value
            let index = DuplicateIndex(items: (onDisk + snapshot.items).lazy.map(\.item))
            let stored = try libraryStore.addItem(
                ItemDocument(item: item, body: ""),
                queuePosition: queuePosition(for: action),
                duplicates: .check(index)
            )
            snapshot.items.append(stored)
            if let order = try? libraryStore.queueStore.load() { snapshot.queueOrder = order }
            errorMessage = nil
            refresh()
            return .added
        } catch let duplicate as DuplicateItemError {
            // The existing item may not be in the snapshot yet.
            refresh()
            return .alreadyInLibrary(duplicate.existingID)
        } catch {
            return addFailed(error)
        }
    }

    private func addFailed(_ error: Error) -> AddOutcome {
        let message = "Could not add item: \(error.localizedDescription)"
        errorMessage = message
        return .failed(message)
    }

    func applyMatch(_ candidate: MatchCandidate, to existing: StoredItem) async {
        guard let libraryStore = openLibraryStore() else { return }
        do {
            let hydrated = try await searchCoordinator.prepareForAdding(candidate)
            prefetchCover(hydrated.coverURL)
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
    ) async -> AddOutcome {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return .failed("Enter a title.") }
        let cleanCreator = creator?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = Item(
            type: type,
            title: cleanTitle,
            creator: cleanCreator?.isEmpty == true ? nil : cleanCreator,
            year: year,
            added: .today()
        )
        return await saveNewItem(item, action: action)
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
        guard let libraryStore = openLibraryStore() else { return }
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
        guard let libraryStore = openLibraryStore() else { return }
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
        guard let libraryStore = openLibraryStore() else { return }
        do {
            try ItemDeleter(libraryStore: libraryStore).clearIgnoredIDs()
            snapshot.config.ignoredIDs = [:]
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Could not clear ignored IDs: \(error.localizedDescription)"
        }
    }

    // MARK: - Piece Folders

    var clippingsFolderURL: URL { clippings.folderURL ?? bookmarkStore.defaultClippingsURL }
    var isUsingCustomClippingsBookmark: Bool { clippings.isUsingCustomBookmark }
    var clippingsStatusMessage: String? { clippings.statusMessage }
    var deepwellFolderURL: URL? { deepwell.folderURL }
    var isUsingCustomDeepwellBookmark: Bool { deepwell.isUsingCustomBookmark }
    var deepwellStatusMessage: String? { deepwell.statusMessage }

    func setClippingsFolder(_ url: URL) { clippings.setFolder(url) }
    func resetClippingsFolderToDefault() { clippings.clearFolder() }
    func setDeepwellFolder(_ url: URL) { deepwell.setFolder(url) }
    func clearDeepwellFolder() { deepwell.clearFolder() }

    private func makePieceFolderSource(_ kind: PieceFolderSource.Kind) -> PieceFolderSource {
        PieceFolderSource(
            kind: kind,
            bookmarkStore: bookmarkStore,
            siteLists: { [weak self] in self?.snapshot.config.siteLists ?? .default },
            onPiecesChange: { [weak self] in self?.mergePieces() }
        )
    }

    private func mergePieces() {
        pieces = PieceMerger.merge(clippings?.pieces ?? [], deepwell?.pieces ?? [])
    }

    private func loadPieceFolders() {
        clippings.load()
        deepwell.load()
    }

    func updateSiteLists(_ siteLists: SiteLists) {
        guard let libraryStore = openLibraryStore() else { return }
        guard saveConfig(in: libraryStore, failureMessage: "Could not save site lists", { $0.siteLists = siteLists }) else {
            return
        }
        errorMessage = nil
        loadPieceFolders()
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
            saveConfig(in: libraryStore, failureMessage: "Could not save first-run progress") { guide.record(in: &$0) }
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
        guard let libraryStore = openLibraryStore() else { return }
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
        guard let libraryStore = openLibraryStore() else { return }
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

    func searchBooksForImportReview(query: String) async throws -> [MatchCandidate] {
        try await openLibraryClient.search(query: query)
    }

    /// Searches the metadata source that fits the review list: Open Library for Goodreads, TMDB for IMDb.
    func searchForImportReview(query: String, in reviewListURL: URL) async throws -> [MatchCandidate] {
        if reviewService(for: reviewListURL) == IMDbImporter.serviceName {
            return try await tmdbClient?.search(query: query) ?? []
        }
        return try await searchBooksForImportReview(query: query)
    }

    func resolveReviewRowWithMatch(
        _ row: ReviewRow,
        candidate: MatchCandidate,
        in reviewListURL: URL
    ) async {
        guard let libraryStore = openLibraryStore() else { return }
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
            prefetchCover(candidate.coverURL)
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
        guard let libraryStore = openLibraryStore() else { return }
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
        guard let libraryStore = openLibraryStore() else { return }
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

    /// A series position is logged as an episode entry dated today (+1 in the menu bar, the Now list).
    func logProgress(_ progress: AttemptProgress, for stored: StoredItem) {
        if stored.item.type == .series, case let .seasonEpisode(season, episode) = progress {
            logEpisode(season: season, episode: episode, on: .today(), for: stored)
            return
        }
        mutate(stored) { item in
            try item.logProgress(progress)
        }
    }

    /// Adds a dated episode entry, starting the attempt first when the series is queued.
    func logEpisode(season: Int, episode: Int, on date: CalendarDate, for stored: StoredItem) {
        var result: EpisodeLogResult?
        let saved = mutate(stored) { item in
            result = try item.logEpisode(season: season, episode: episode, on: date)
        }
        if saved, result?.offersSeriesFinish == true {
            seriesFinishOffer = SeriesFinishOffer(itemID: stored.id, title: stored.item.title, date: date)
        }
    }

    func deleteEpisodeEntry(_ entry: EpisodeEntry, for stored: StoredItem) {
        mutate(stored) { item in
            try item.deleteEpisodeEntry(entry)
        }
    }

    /// "Finish the series?" › Finish: ends the attempt on the final episode's date.
    func confirmSeriesFinish() {
        guard let offer = seriesFinishOffer else { return }
        seriesFinishOffer = nil
        guard let stored = item(for: offer.itemID) else { return }
        finishAttempt(for: stored, on: offer.date)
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
        guard let libraryStore = openLibraryStore() else { return }
        let sanitized = PaceSettings(
            pagesPerDay: max(1, pace.pagesPerDay),
            episodesPerDay: max(1, pace.episodesPerDay),
            lessonsPerTwoDays: max(1, pace.lessonsPerTwoDays)
        )
        guard sanitized != snapshot.config.pace else { return }
        guard saveConfig(in: libraryStore, failureMessage: "Could not save pace settings", { $0.pace = sanitized }) else {
            return
        }
        errorMessage = nil
        reconcileDeadlineReminders()
    }

    func updateDeadlineReminders(_ settings: DeadlineReminderSettings) {
        guard let libraryStore = openLibraryStore() else { return }
        let parsed = DeadlineReminderScheduler.parseTime(settings.time)
        let sanitized = DeadlineReminderSettings(
            enabled: settings.enabled,
            time: DeadlineReminderScheduler.formatTime(hour: parsed.hour, minute: parsed.minute)
        )
        guard sanitized != snapshot.config.deadlineReminders else { return }
        guard saveConfig(
            in: libraryStore,
            failureMessage: "Could not save deadline reminder settings",
            { $0.deadlineReminders = sanitized }
        ) else {
            return
        }
        errorMessage = nil
        reconcileDeadlineReminders()
    }

    func updateSessionLength(minutes: Int) {
        guard minutes > 0 else { return }
        guard let libraryStore = openLibraryStore() else { return }
        guard minutes != snapshot.config.sessions.defaultLengthMinutes else { return }
        guard saveConfig(in: libraryStore, failureMessage: "Could not save session settings", {
            $0.sessions.defaultLengthMinutes = minutes
        }) else {
            return
        }
        errorMessage = nil
    }

    /// Pages, episodes or lessons per session (spec-v2 §4), stored in `Cairn.yaml`.
    func updateAmountPerSession(_ keyPath: WritableKeyPath<SessionSettings, Int>, to amount: Int) {
        let clamped = min(max(1, amount), 999)
        guard let libraryStore = openLibraryStore() else { return }
        guard clamped != snapshot.config.sessions[keyPath: keyPath] else { return }
        guard saveConfig(in: libraryStore, failureMessage: "Could not save session settings", {
            $0.sessions[keyPath: keyPath] = clamped
        }) else {
            return
        }
        errorMessage = nil
    }

    func queueAgain(for stored: StoredItem, placement: QueuePlacement) {
        guard let libraryStore = openLibraryStore() else { return }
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
        guard let libraryStore = openLibraryStore() else { return }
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

    /// Returns whether the item file was written.
    @discardableResult
    private func mutate(_ stored: StoredItem, transform: (inout Item) throws -> Void) -> Bool {
        guard let libraryStore = openLibraryStore() else { return false }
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
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// The open library's store; while the library is still opening, says so and returns nil.
    private func openLibraryStore() -> LibraryStore? {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return nil
        }
        return libraryStore
    }

    /// Saves a changed copy of `Cairn.yaml`'s config and keeps it; returns whether it was saved.
    @discardableResult
    private func saveConfig(
        in libraryStore: LibraryStore,
        failureMessage: String,
        _ change: (inout CairnConfig) -> Void
    ) -> Bool {
        var updated = snapshot.config
        change(&updated)
        do {
            try libraryStore.configStore.save(updated)
            snapshot.config = updated
            return true
        } catch {
            errorMessage = "\(failureMessage): \(error.localizedDescription)"
            return false
        }
    }

    /// Fetches a cover into the cache in the background, so it is ready when the item shows.
    private func prefetchCover(_ url: URL?) {
        guard let url else { return }
        let cache = coverCache
        Task { _ = try? await cache.data(for: url) }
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
