import XCTest
@testable import CairnNotifications
@testable import CairnModel
@testable import CairnQueue

/// Behind alerts (spec-v2 §3), planned through the same reconcile as deadline reminders.
///
/// The fixture is the spec's example: page 312 of 796 at 30 pages a day on Fri 11 Dec 2026 finishes on
/// 28 Dec, inside the 3 days' slack before a 30 Dec deadline, so the book is behind. With no more
/// progress it would miss the deadline from Mon 14 Dec (14 Dec + 17 days = 31 Dec).
final class BehindAlertSchedulerTests: XCTestCase {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private let bookID = UUID(uuidString: "7F3C1234-5678-49AB-8DEF-0123456789AB")!
    private let today = CalendarDate(year: 2026, month: 12, day: 11)
    private let pace = PaceSettings(pagesPerDay: 30)

    private func date(_ day: Int, hour: Int = 19, minute: Int = 42) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func book(
        page: Int = 312,
        loggedAt: Date? = nil,
        deadlineDay: Int = 30,
        deadline: CalendarDate? = nil
    ) -> Item {
        Item(
            id: bookID,
            type: .book,
            title: "The Brothers Karamazov",
            length: ItemLength(value: 796, unit: .pages),
            added: CalendarDate(year: 2026, month: 11, day: 1),
            deadline: Deadline(
                date: deadline ?? CalendarDate(year: 2026, month: 12, day: deadlineDay),
                note: "book club"
            ),
            attempts: [
                Attempt(
                    start: .day(CalendarDate(year: 2026, month: 11, day: 20)),
                    progress: .page(page),
                    progressLogged: loggedAt
                ),
            ]
        )
    }

    private var behindID: String { ScheduledNotification.behindIdentifier(for: bookID, level: .behind) }
    private var willMissID: String { ScheduledNotification.behindIdentifier(for: bookID, level: .willMiss) }
    private var deadlineID: String { ScheduledNotification.identifier(for: bookID, kind: .deadlineReminder) }

    private func makeScheduler(
        client: RecordingNotificationCenterClient,
        state: InMemoryBehindAlertStateStore = InMemoryBehindAlertStateStore()
    ) -> DeadlineReminderScheduler {
        DeadlineReminderScheduler(client: client, calendar: calendar, behindAlertState: state)
    }

    private func reconcile(
        _ scheduler: DeadlineReminderScheduler,
        items: [Item],
        behindAlerts: Bool = true,
        deviceSends: Bool = true,
        day: Int = 11,
        hour: Int = 19
    ) async throws -> [ScheduledNotification] {
        try await scheduler.reconcile(
            items: items,
            pace: pace,
            settings: .default,
            behindAlerts: behindAlerts,
            deviceSends: deviceSends,
            today: CalendarDate(year: 2026, month: 12, day: day),
            now: date(day, hour: hour)
        )
    }

    // MARK: - Alerting once, and again on worsening

    func testAnItemThatFirstFallsBehindAlertsNowAndPlansTheWillMissAlertForTheDayItWouldMiss() async throws {
        let client = RecordingNotificationCenterClient()
        let scheduler = makeScheduler(client: client)

        let planned = try await reconcile(scheduler, items: [book()])

        XCTAssertEqual(planned.map(\.identifier), [behindID, willMissID])
        let now = try XCTUnwrap(client.added[behindID])
        XCTAssertEqual(now.title, "Behind on The Brothers Karamazov")
        XCTAssertEqual(
            now.body,
            "At 30 pages a day you'd finish 28 Dec, inside the 3 days' slack before 30 Dec (book club)."
        )
        XCTAssertNil(now.fireDateComponents, "Delivered straight away")
        XCTAssertEqual(now.categoryIdentifier, BehindAlertCategory.identifier)
        XCTAssertEqual(now.userInfo, ["itemID": bookID.uuidString])

        let later = try XCTUnwrap(client.added[willMissID])
        XCTAssertEqual(later.title, "Will miss: The Brothers Karamazov")
        XCTAssertEqual(later.fireDateComponents, DateComponents(year: 2026, month: 12, day: 14, hour: 9, minute: 0))
        XCTAssertEqual(
            later.body,
            "At 30 pages a day you'd finish 31 Dec, after your 30 Dec deadline (book club)."
        )
    }

    func testABehindAlertIsNotPlannedAgainAtTheSameLevel() async throws {
        let client = RecordingNotificationCenterClient()
        let scheduler = makeScheduler(client: client)
        _ = try await reconcile(scheduler, items: [book()])
        client.reset()

        let again = try await reconcile(scheduler, items: [book()], hour: 20)

        XCTAssertEqual(again.map(\.identifier), [willMissID], "Only the future will-miss alert is planned again")
        XCTAssertNil(client.added[behindID])
    }

    func testWorseningToWillMissAlertsOnceMoreAndThenStops() async throws {
        let client = RecordingNotificationCenterClient()
        let state = InMemoryBehindAlertStateStore()
        let scheduler = makeScheduler(client: client, state: state)
        _ = try await reconcile(scheduler, items: [book()])

        // The owner moved the deadline earlier, so the book will miss it now.
        client.reset()
        let worse = try await reconcile(scheduler, items: [book(deadlineDay: 27)], hour: 20)
        XCTAssertEqual(worse.map(\.identifier), [willMissID])
        XCTAssertNil(try XCTUnwrap(client.added[willMissID]).fireDateComponents)
        XCTAssertEqual(state.load().records[bookID]?.level, .willMiss)

        client.reset()
        let quiet = try await reconcile(scheduler, items: [book(deadlineDay: 27)], hour: 21)
        XCTAssertEqual(quiet, [])
        XCTAssertEqual(client.authorizationRequests, 2, "No alert to add, so no permission prompt")
    }

    func testAPlannedWillMissAlertThatHasFiredIsNotSentAgain() async throws {
        let client = RecordingNotificationCenterClient()
        let scheduler = makeScheduler(client: client)
        _ = try await reconcile(scheduler, items: [book()])

        // Mon 14 Dec at 10:00: the 09:00 will-miss alert has fired and the book will miss.
        client.reset()
        let planned = try await reconcile(scheduler, items: [book()], day: 14, hour: 10)
        XCTAssertEqual(planned, [])
    }

    // MARK: - Logging progress resets

    func testLoggingProgressResetsTheAlertWithoutAlertingAndItAlertsAgainWhenItFallsBehindLater() async throws {
        let client = RecordingNotificationCenterClient()
        let state = InMemoryBehindAlertStateStore()
        let scheduler = makeScheduler(client: client, state: state)
        _ = try await reconcile(scheduler, items: [book()])

        // 20:30: the owner reads 60 pages. At page 372 they finish on 26 Dec, on time.
        client.reset()
        let afterLog = try await reconcile(
            scheduler,
            items: [book(page: 372, loggedAt: date(11, hour: 20, minute: 30))],
            hour: 21
        )
        XCTAssertTrue(afterLog.allSatisfy { $0.fireDateComponents != nil }, "Logging progress never alerts by itself")
        // With no more reading, 424 pages take 15 days: behind from Sun 13 Dec (finish 28 Dec).
        XCTAssertEqual(afterLog.map(\.identifier), [behindID])
        XCTAssertEqual(
            client.added[behindID]?.fireDateComponents,
            DateComponents(year: 2026, month: 12, day: 13, hour: 9, minute: 0)
        )
        XCTAssertEqual(state.load().records[bookID]?.level, BehindAlertLevel.none)
        XCTAssertEqual(state.load().records[bookID]?.scheduledLevel, .behind)
    }

    func testLoggingProgressWhileStillBehindTakesThatLevelAsKnown() async throws {
        let client = RecordingNotificationCenterClient()
        let state = InMemoryBehindAlertStateStore()
        let scheduler = makeScheduler(client: client, state: state)
        _ = try await reconcile(scheduler, items: [book()])

        // Three pages more: 481 pages still take 17 days, so the book is still behind.
        client.reset()
        let afterLog = try await reconcile(
            scheduler,
            items: [book(page: 315, loggedAt: date(11, hour: 20))],
            hour: 21
        )
        XCTAssertEqual(afterLog.map(\.identifier), [willMissID])
        XCTAssertNotNil(afterLog.first?.fireDateComponents)
        XCTAssertEqual(state.load().records[bookID]?.level, .behind)
        XCTAssertEqual(state.load().records[bookID]?.progressLogged, date(11, hour: 20))
    }

    func testAnItemThatRecoveredWithoutALogCanAlertAgain() async throws {
        let client = RecordingNotificationCenterClient()
        let scheduler = makeScheduler(client: client)
        _ = try await reconcile(scheduler, items: [book()])

        // The deadline moved to 10 Jan, so the book is on time; then it moved back to 30 Dec.
        _ = try await reconcile(scheduler, items: [book(deadline: CalendarDate(year: 2027, month: 1, day: 10))], hour: 20)
        client.reset()
        let again = try await reconcile(scheduler, items: [book()], hour: 21)
        XCTAssertEqual(again.first?.identifier, behindID)
        XCTAssertNil(again.first?.fireDateComponents)
    }

    func testAScheduledAlertThatFiredCountsAsSentAfterAnotherDeviceLoggedProgress() async throws {
        let client = RecordingNotificationCenterClient()
        let scheduler = makeScheduler(client: client)
        _ = try await reconcile(scheduler, items: [book(loggedAt: date(10))])

        // The iPhone logged progress and the library synced: page 400 leaves 14 days, so with no more
        // reading the book is behind from Mon 14 Dec and will miss from Thu 17 Dec.
        let synced = book(page: 400, loggedAt: date(11, hour: 20))
        let afterSync = try await reconcile(scheduler, items: [synced], hour: 21)
        XCTAssertEqual(afterSync.map(\.identifier), [behindID])
        XCTAssertEqual(afterSync.first?.fireDateComponents?.day, 14)

        // Wed 16 Dec: the 14 Dec alert has fired, so only the will-miss alert is planned.
        client.reset()
        let later = try await reconcile(scheduler, items: [synced], day: 16, hour: 8)
        XCTAssertEqual(later.map(\.identifier), [willMissID])
        XCTAssertEqual(later.first?.fireDateComponents?.day, 17)
    }

    // MARK: - Settings and the device rule

    func testNothingIsPlannedWhenBehindAlertsAreOffAndPendingOnesAreRemoved() async throws {
        let client = RecordingNotificationCenterClient(pending: ["cairn.behind.will-miss.\(bookID.uuidString)", "other"])
        let state = InMemoryBehindAlertStateStore()
        let scheduler = makeScheduler(client: client, state: state)

        let planned = try await reconcile(scheduler, items: [book()], behindAlerts: false)

        XCTAssertEqual(planned, [])
        XCTAssertEqual(client.pending, ["other"])
        XCTAssertEqual(state.load(), .empty)
        XCTAssertEqual(client.authorizationRequests, 0)
    }

    func testNothingOfEitherKindIsPlannedWhenThisDeviceDoesNotSend() async throws {
        let queued = Item(
            type: .film,
            title: "Stalker",
            added: CalendarDate(year: 2026, month: 11, day: 1),
            queued: true,
            deadline: Deadline(date: CalendarDate(year: 2026, month: 12, day: 31))
        )
        let client = RecordingNotificationCenterClient(pending: [deadlineID, "other"])
        let scheduler = makeScheduler(client: client)

        let planned = try await reconcile(scheduler, items: [book(), queued], deviceSends: false)

        XCTAssertEqual(planned, [])
        XCTAssertEqual(client.pending, ["other"])
        XCTAssertEqual(client.authorizationRequests, 0)

        let sending = try await reconcile(scheduler, items: [book(), queued], deviceSends: true)
        XCTAssertEqual(Set(sending.map(\.kind)), [.behindAlert, .deadlineReminder])
    }

    func testDeniedPermissionKeepsTheStateSoTheAlertIsTriedAgain() async throws {
        let client = RecordingNotificationCenterClient(granted: false)
        let state = InMemoryBehindAlertStateStore()
        let scheduler = makeScheduler(client: client, state: state)

        _ = try await reconcile(scheduler, items: [book()])

        XCTAssertEqual(state.load(), .empty)
    }

    // MARK: - Namespaces

    func testBehindAlertsAndDeadlineRemindersDoNotTouchEachOthersIdentifiers() async throws {
        let filmID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let film = Item(
            id: filmID,
            type: .film,
            title: "Stalker",
            added: CalendarDate(year: 2026, month: 11, day: 1),
            queued: true,
            deadline: Deadline(date: CalendarDate(year: 2026, month: 12, day: 31))
        )
        let filmDeadlineID = ScheduledNotification.identifier(for: filmID, kind: .deadlineReminder)
        let client = RecordingNotificationCenterClient()
        let scheduler = makeScheduler(client: client)

        let planned = try await reconcile(scheduler, items: [book(), film])
        XCTAssertEqual(Set(planned.map(\.identifier)), [behindID, willMissID, filmDeadlineID])
        XCTAssertTrue(filmDeadlineID.hasPrefix(ScheduledNotification.deadlineIdentifierPrefix))
        XCTAssertFalse(behindID.hasPrefix(ScheduledNotification.deadlineIdentifierPrefix))
        XCTAssertFalse(filmDeadlineID.hasPrefix(ScheduledNotification.behindIdentifierPrefix))

        // Turning behind alerts off removes only behind alerts.
        _ = try await reconcile(scheduler, items: [book(), film], behindAlerts: false, hour: 20)
        XCTAssertEqual(client.pending, [filmDeadlineID])

        // Turning deadline reminders off removes only deadline reminders.
        _ = try await scheduler.reconcile(
            items: [book(), film],
            pace: pace,
            settings: DeadlineReminderSettings(enabled: false),
            behindAlerts: true,
            today: today,
            now: date(11, hour: 21)
        )
        XCTAssertEqual(client.pending, [willMissID])
    }

    func testOnlyInProgressItemsWithADeadlineAreConsidered() {
        var paused = book()
        paused.attempts[0].paused = true
        var noDeadline = book()
        noDeadline.deadline = nil

        let plan = BehindAlertPlanner.plan(
            items: [paused, noDeadline],
            pace: pace,
            state: .empty,
            today: today,
            now: date(11),
            calendar: calendar
        )
        XCTAssertEqual(plan, BehindAlertPlan(alerts: [], state: .empty))
    }

    func testTheStateRoundTripsThroughUserDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "BehindAlertSchedulerTests"))
        defaults.removePersistentDomain(forName: "BehindAlertSchedulerTests")
        let store = UserDefaultsBehindAlertStateStore(defaults: defaults)
        XCTAssertEqual(store.load(), .empty)

        let state = BehindAlertState(records: [
            bookID: BehindAlertRecord(
                level: .behind,
                progressLogged: date(11),
                scheduledLevel: .willMiss,
                scheduledFireDate: date(14, hour: 9, minute: 0)
            ),
        ])
        store.save(state)
        XCTAssertEqual(UserDefaultsBehindAlertStateStore(defaults: defaults).load(), state)
    }
}

private final class RecordingNotificationCenterClient: NotificationCenterClient, @unchecked Sendable {
    private let lock = NSLock()
    private let granted: Bool
    private var pendingIDs: [String]
    private var addedByID: [String: ScheduledNotification] = [:]
    private var authorizationCount = 0

    init(granted: Bool = true, pending: [String] = []) {
        self.granted = granted
        self.pendingIDs = pending
    }

    var pending: [String] { lock.withLock { pendingIDs } }
    var added: [String: ScheduledNotification] { lock.withLock { addedByID } }
    var authorizationRequests: Int { lock.withLock { authorizationCount } }

    /// Forgets what was added, keeping what is pending.
    func reset() {
        lock.withLock { addedByID = [:] }
    }

    func requestAuthorization() async throws -> Bool {
        lock.withLock {
            authorizationCount += 1
            return granted
        }
    }

    func pendingNotificationIdentifiers() async -> [String] {
        lock.withLock { pendingIDs }
    }

    func add(_ request: ScheduledNotification) async throws {
        lock.withLock {
            addedByID[request.identifier] = request
            pendingIDs.removeAll { $0 == request.identifier }
            // A request with no fire date is delivered at once, so it never stays pending.
            if request.fireDateComponents != nil {
                pendingIDs.append(request.identifier)
            }
        }
    }

    func removePending(identifiers: [String]) {
        lock.withLock {
            let remove = Set(identifiers)
            pendingIDs.removeAll { remove.contains($0) }
        }
    }
}
