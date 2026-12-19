import Foundation
import Observation
import UserNotifications
import CairnLibrary
import CairnModel
import CairnNotifications
import CairnQueue
import CairnSessions

/// The iPhone's tabs (spec-v2 §6).
enum PhoneTab: Hashable {
    case today
    case now
    case settings
}

/// Reads and writes the shared iCloud Drive › Cairn library on the iPhone (spec-v2 §6, §7),
/// builds the Today snapshot, and sends Cairn's notifications (spec-v2 §3).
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
    /// Set after the final episode of a bounded run is logged; the shell asks "Finish the series?".
    var seriesFinishOffer: SeriesFinishOffer?

    private let folderStore: LibraryFolderStore
    private var libraryStore: LibraryStore?
    private var watcher: LibraryWatcher?
    private var openTask: Task<Void, Never>?
    private var generation = 0
    private var identityObserver: NSObjectProtocol?
    private let scheduler: DeadlineReminderScheduler
    private var todayTask: Task<Void, Never>?
    private var pendingOpenItemID: UUID?

    /// Calendar-backed sessions, shared with the Mac app's model.
    let sessions = SessionsModel()

    /// The Today tab (spec-v2 §6), rebuilt when the library or the calendar changes.
    private(set) var today = TodaySnapshot.empty

    /// The selected tab and each tab's navigation stack, so a notification can open an item page.
    var selectedTab: PhoneTab = .today
    var todayPath: [UUID] = []
    var nowPath: [UUID] = []

    /// A short confirmation shown at the bottom of the screen ("Moved to Tue 15 Dec, 21:00").
    var toast: String?

    init(
        folderStore: LibraryFolderStore = LibraryFolderStore(),
        scheduler: DeadlineReminderScheduler = DeadlineReminderScheduler(
            behindAlertState: UserDefaultsBehindAlertStateStore()
        )
    ) {
        self.folderStore = folderStore
        self.scheduler = scheduler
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
    var config: CairnConfig { snapshot.config }
    var usualTimeFallback: ClockTime { sessions.usualTimeFallback(in: snapshot.config) }
    var isReady: Bool { libraryStore != nil }

    func item(for id: UUID) -> StoredItem? {
        snapshot.items.first { $0.id == id }
    }

    // MARK: - Editing items

    /// A series position is logged as an episode entry dated today, so +1 adds one entry.
    func logProgress(_ progress: AttemptProgress, for id: UUID) {
        guard let stored = item(for: id), stored.item.type == .series,
              case let .seasonEpisode(season, episode) = progress else {
            mutate(id) { try $0.logProgress(progress) }
            return
        }
        let today = CalendarDate.today()
        var result: EpisodeLogResult?
        let saved = mutate(id) { result = try $0.logEpisode(season: season, episode: episode, on: today) }
        if saved, result?.offersSeriesFinish == true {
            seriesFinishOffer = SeriesFinishOffer(itemID: id, title: stored.item.title, date: today)
        }
    }

    /// "Finish the series?" › Finish: ends the attempt on the final episode's date.
    func confirmSeriesFinish() {
        guard let offer = seriesFinishOffer else { return }
        seriesFinishOffer = nil
        finish(offer.itemID, on: offer.date)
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

    /// Time to Start › Start: opens an attempt today.
    func start(_ id: UUID, on date: CalendarDate = .today()) {
        mutate(id) { try $0.startAttempt(on: date) }
    }

    func setDeadline(_ date: CalendarDate, for id: UUID) {
        mutate(id) { item in
            guard let deadline = item.deadline else { return }
            item.deadline = Deadline(date: date, note: deadline.note)
        }
    }

    /// Push Deadline: the projected finish + 3 days (spec-v2 §2), or nil when the item is not behind.
    func pushToDate(for id: UUID, today: CalendarDate = .today()) -> CalendarDate? {
        guard let item = item(for: id)?.item, item.deadline != nil else { return nil }
        let status = DeadlineEngine.behindStatus(for: item, pace: pace, today: today)
        return status.state == .none ? nil : status.pushToDate
    }

    // MARK: - Settings (Cairn.yaml)

    func updateDeadlineReminders(_ settings: DeadlineReminderSettings) {
        let parsed = DeadlineReminderScheduler.parseTime(settings.time)
        let sanitized = DeadlineReminderSettings(
            enabled: settings.enabled,
            time: DeadlineReminderScheduler.formatTime(hour: parsed.hour, minute: parsed.minute)
        )
        guard sanitized != snapshot.config.deadlineReminders else { return }
        if saveConfig(failureMessage: "Could not save deadline reminder settings", { $0.deadlineReminders = sanitized }) {
            reconcileNotifications()
        }
    }

    func updateBehindAlerts(_ enabled: Bool) {
        guard enabled != snapshot.config.behindAlerts else { return }
        if saveConfig(failureMessage: "Could not save behind alert settings", { $0.behindAlerts = enabled }) {
            reconcileNotifications()
        }
    }

    func updateSessionLength(minutes: Int) {
        guard minutes > 0, minutes != snapshot.config.sessions.defaultLengthMinutes else { return }
        saveConfig(failureMessage: "Could not save session settings") { $0.sessions.defaultLengthMinutes = minutes }
    }

    /// Pages, episodes or lessons per session (spec-v2 §4).
    func updateAmountPerSession(_ keyPath: WritableKeyPath<SessionSettings, Int>, to amount: Int) {
        let clamped = min(max(1, amount), 999)
        guard clamped != snapshot.config.sessions[keyPath: keyPath] else { return }
        saveConfig(failureMessage: "Could not save session settings") { $0.sessions[keyPath: keyPath] = clamped }
    }

    @discardableResult
    private func saveConfig(failureMessage: String, _ change: (inout CairnConfig) -> Void) -> Bool {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return false
        }
        var updated = snapshot.config
        change(&updated)
        do {
            try libraryStore.configStore.save(updated)
            snapshot.config = updated
            if errorMessage?.hasPrefix(failureMessage) == true {
                errorMessage = nil
            }
            return true
        } catch {
            errorMessage = "\(failureMessage): \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Today and notifications

    /// Rebuilds the Today snapshot from the library and the calendar. Never prompts for calendar access.
    func refreshToday() {
        guard libraryStore != nil else { return }
        let items = snapshot.items.map(\.item)
        let pace = pace
        let fallback = usualTimeFallback
        let sessions = sessions
        todayTask?.cancel()
        todayTask = Task { @MainActor [weak self] in
            let built = await sessions.todaySnapshot(items: items, pace: pace, usualTimeFallback: fallback)
            guard !Task.isCancelled else { return }
            self?.today = built
            let choices = await sessions.rescheduleChoices(for: PhoneLibraryModel.sessionsWithMenus(in: built), usualTimeFallback: fallback)
            guard !Task.isCancelled else { return }
            self?.sessionChoices = choices
        }
    }

    /// The reschedule choices of each session Today shows, by session ID.
    private(set) var sessionChoices: [String: ItemSessionRow] = [:]

    /// Up next, the first three of Coming Up, and every missed session.
    static func sessionsWithMenus(in snapshot: TodaySnapshot) -> [Session] {
        var sessions = [snapshot.nextSession].compactMap { $0 } + snapshot.laterSessions.prefix(3)
        for row in snapshot.rows {
            switch row.action {
            case .catchUp(let missed?, _): sessions.append(missed)
            case .move(let missed, _): sessions.append(missed)
            default: break
            }
        }
        return sessions
    }

    /// The same reconcile as the Mac (spec-v2 §3). The iPhone always sends; the first run asks for
    /// notification permission. Behind-alert state is kept per device.
    func reconcileNotifications() {
        guard libraryStore != nil else { return }
        let items = snapshot.items.map(\.item)
        let pace = pace
        let settings = snapshot.config.deadlineReminders
        let behindAlerts = snapshot.config.behindAlerts
        let scheduler = scheduler
        Task {
            _ = try? await scheduler.reconcile(
                items: items,
                pace: pace,
                settings: settings,
                behindAlerts: behindAlerts,
                deviceSends: true
            )
        }
    }

    /// The iPhone sends Cairn's notifications, so it asks on first use rather than waiting for the
    /// first reminder to schedule. iOS shows the prompt once; later calls return the stored answer.
    private func requestNotificationPermission() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    /// Asks for calendar access on first use and loads the calendars, then rebuilds Today.
    func prepareSessions() async {
        await sessions.prepare(usualTimeFallback: usualTimeFallback)
        refreshToday()
    }

    // MARK: - Behind alert actions (spec-v2 §3)

    /// Push Deadline from the lock screen: projected finish + 3 days, without opening the app.
    func pushDeadlineFromBehindAlert(itemID: UUID) async {
        guard await waitForLibrary() else { return }
        guard let date = pushToDate(for: itemID) else { return }
        setDeadline(date, for: itemID)
    }

    /// Add Session from the lock screen: the next free evening, usual time, default length.
    func addSessionFromBehindAlert(itemID: UUID) async {
        guard await waitForLibrary(), let item = item(for: itemID)?.item else { return }
        do {
            try await sessions.bookNextFreeEvening(
                for: item,
                lengthMinutes: snapshot.config.sessions.defaultLengthMinutes,
                usualTimeFallback: usualTimeFallback
            )
            refreshToday()
        } catch {
            errorMessage = "Could not add a session for \(item.title): \(error.localizedDescription)"
        }
    }

    /// Waits up to 20 seconds for the library to open, as when iOS launched Cairn for an action.
    private func waitForLibrary() async -> Bool {
        for _ in 0..<40 {
            if libraryStore != nil { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return libraryStore != nil
    }

    /// Open, or a tap on any Cairn notification: the item page.
    func openItem(_ itemID: UUID) {
        guard libraryStore != nil else {
            pendingOpenItemID = itemID
            return
        }
        guard item(for: itemID) != nil else { return }
        selectedTab = .now
        nowPath = [itemID]
    }

    private func drainPendingActions() {
        if let open = pendingOpenItemID {
            pendingOpenItemID = nil
            openItem(open)
        }
    }

    /// Shows a short confirmation, cleared after a few seconds.
    func showToast(_ text: String) {
        toast = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.toast == text { self?.toast = nil }
        }
    }

    /// Writes one item file through the same store as the Mac, then reloads.
    /// Returns whether the item file was written.
    @discardableResult
    private func mutate(_ id: UUID, transform: (inout Item) throws -> Void) -> Bool {
        guard let libraryStore else {
            errorMessage = "The library is still opening."
            return false
        }
        guard let stored = item(for: id) else { return false }
        do {
            let updated = try libraryStore.mutateItem(stored, transform: transform)
            if let index = snapshot.items.firstIndex(where: { $0.id == updated.id }) {
                snapshot.items[index] = updated
            }
            if errorMessage?.hasPrefix("Could not save") == true {
                errorMessage = nil
            }
            refresh()
            return true
        } catch {
            errorMessage = "Could not save \(stored.item.title): \(error.localizedDescription)"
            return false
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
                self.reconcileNotifications()
                self.refreshToday()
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
            sessions.onCalendarChange = { [weak self] in self?.refreshToday() }
            requestNotificationPermission()
            reconcileNotifications()
            refreshToday()
            drainPendingActions()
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
