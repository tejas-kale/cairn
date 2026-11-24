import XCTest
@testable import CairnNotifications
@testable import CairnModel
@testable import CairnQueue

final class DeadlineReminderSchedulerTests: XCTestCase {
    private let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func calendarDate(_ year: Int, _ month: Int, _ day: Int) -> CalendarDate {
        CalendarDate(year: year, month: month, day: day)
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 8, minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }

    private func makeBook(
        id: UUID = UUID(),
        title: String = "The Brothers Karamazov",
        pages: Int = 840,
        queued: Bool = true,
        deadline: Deadline? = nil,
        attempts: [Attempt] = []
    ) -> Item {
        Item(
            id: id,
            type: .book,
            title: title,
            length: ItemLength(value: pages, unit: .pages),
            added: calendarDate(2026, 1, 1),
            queued: queued,
            deadline: deadline,
            attempts: attempts
        )
    }

    // MARK: - Slice 1: Planning at configured time, body text, and enabled toggle

    func testPlansNotificationAtDefault0900AndCustomTimeWithAndWithoutNote() {
        // 840 pages at 30 pages/day = 28 days + 3 days slack = 31 days before 15 Feb 2026 -> 15 Jan 2026.
        let bookWithNoteID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let filmNoNoteID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        let bookWithNote = makeBook(
            id: bookWithNoteID,
            title: "The Brothers Karamazov",
            pages: 840,
            deadline: Deadline(date: calendarDate(2026, 2, 15), note: "book club")
        )
        // Film: 1 day + 3 days slack = 4 days before 2026-02-15 -> 2026-02-11
        let filmNoNote = Item(
            id: filmNoNoteID,
            type: .film,
            title: "Stalker",
            added: calendarDate(2026, 1, 1),
            queued: true,
            deadline: Deadline(date: calendarDate(2026, 2, 15), note: nil)
        )

        let today = calendarDate(2026, 1, 10)
        let now = utcDate(2026, 1, 10, hour: 8, minute: 0)

        let defaultPlanned = DeadlineReminderScheduler.plannedNotifications(
            items: [bookWithNote, filmNoNote],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "09:00"),
            today: today,
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(defaultPlanned.count, 2)

        let first = tryUnwrap(defaultPlanned.first { $0.itemID == bookWithNoteID })
        XCTAssertEqual(first.identifier, "cairn.deadline.\(bookWithNoteID.uuidString)")
        XCTAssertEqual(first.title, "Time to start")
        XCTAssertEqual(first.body, "Start The Brothers Karamazov today to finish by 15 Feb (book club)")
        XCTAssertEqual(first.fireDateComponents.year, 2026)
        XCTAssertEqual(first.fireDateComponents.month, 1)
        XCTAssertEqual(first.fireDateComponents.day, 15)
        XCTAssertEqual(first.fireDateComponents.hour, 9)
        XCTAssertEqual(first.fireDateComponents.minute, 0)
        XCTAssertEqual(first.userInfo, ["itemID": bookWithNoteID.uuidString])

        let second = tryUnwrap(defaultPlanned.first { $0.itemID == filmNoNoteID })
        XCTAssertEqual(second.identifier, "cairn.deadline.\(filmNoNoteID.uuidString)")
        XCTAssertEqual(second.body, "Start Stalker today to finish by 15 Feb")
        XCTAssertEqual(second.fireDateComponents.year, 2026)
        XCTAssertEqual(second.fireDateComponents.month, 2)
        XCTAssertEqual(second.fireDateComponents.day, 11)
        XCTAssertEqual(second.fireDateComponents.hour, 9)
        XCTAssertEqual(second.fireDateComponents.minute, 0)

        let customTimePlanned = DeadlineReminderScheduler.plannedNotifications(
            items: [bookWithNote],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "18:30"),
            today: today,
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(customTimePlanned.count, 1)
        XCTAssertEqual(customTimePlanned[0].fireDateComponents.hour, 18)
        XCTAssertEqual(customTimePlanned[0].fireDateComponents.minute, 30)

        let disabledPlanned = DeadlineReminderScheduler.plannedNotifications(
            items: [bookWithNote, filmNoNote],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: false, time: "09:00"),
            today: today,
            now: now,
            calendar: utcCalendar
        )
        XCTAssertTrue(disabledPlanned.isEmpty)
    }

    // MARK: - Slice 2: Status filtering, past fire date skipping, and invalid time fallback

    func testSkipsNonQueuedItemsAndPastStartByDatesAndFallsBackTo0900OnInvalidTime() throws {
        let queuedFutureID = UUID()
        let queuedSameDayFutureFireID = UUID()
        let queuedSameDayPastFireID = UUID()
        let queuedYesterdayStartID = UUID()
        let inProgressID = UUID()
        let pausedID = UUID()
        let doneID = UUID()
        let droppedID = UUID()
        let noDeadlineID = UUID()

        // Today is 2026-02-11, now is 2026-02-11 09:00:00 UTC.
        // Film startBy = deadline - 4 days.
        let today = calendarDate(2026, 2, 11)
        let now = utcDate(2026, 2, 11, hour: 9, minute: 0)

        let items: [Item] = [
            // startBy = 2026-02-12 -> future -> included
            Item(
                id: queuedFutureID,
                type: .film,
                title: "Future Film",
                added: calendarDate(2026, 1, 1),
                queued: true,
                deadline: Deadline(date: calendarDate(2026, 2, 16))
            ),
            // startBy = 2026-02-11 -> at 10:00 > 09:00 -> included when time is 10:00, skipped when time is 09:00
            Item(
                id: queuedSameDayFutureFireID,
                type: .film,
                title: "Today Film",
                added: calendarDate(2026, 1, 1),
                queued: true,
                deadline: Deadline(date: calendarDate(2026, 2, 15))
            ),
            // startBy = 2026-02-10 -> startBy < today -> skipped even if somehow later
            Item(
                id: queuedYesterdayStartID,
                type: .film,
                title: "Yesterday Start Film",
                added: calendarDate(2026, 1, 1),
                queued: true,
                deadline: Deadline(date: calendarDate(2026, 2, 14))
            ),
            // inProgress (open attempt)
            makeBook(
                id: inProgressID,
                title: "In Progress Book",
                pages: 300,
                queued: false,
                deadline: Deadline(date: calendarDate(2026, 3, 15)),
                attempts: [Attempt(start: .day(calendarDate(2026, 2, 1)))]
            ),
            // paused
            makeBook(
                id: pausedID,
                title: "Paused Book",
                pages: 300,
                queued: false,
                deadline: Deadline(date: calendarDate(2026, 3, 15)),
                attempts: [Attempt(start: .day(calendarDate(2026, 2, 1)), paused: true)]
            ),
            // done
            makeBook(
                id: doneID,
                title: "Done Book",
                pages: 300,
                queued: false,
                deadline: Deadline(date: calendarDate(2026, 3, 15)),
                attempts: [Attempt(start: .day(calendarDate(2026, 2, 1)), end: .day(calendarDate(2026, 2, 5)), outcome: .finished)]
            ),
            // dropped
            makeBook(
                id: droppedID,
                title: "Dropped Book",
                pages: 300,
                queued: false,
                deadline: Deadline(date: calendarDate(2026, 3, 15)),
                attempts: [Attempt(start: .day(calendarDate(2026, 2, 1)), end: .day(calendarDate(2026, 2, 5)), outcome: .dropped)]
            ),
            // queued without deadline
            makeBook(
                id: noDeadlineID,
                title: "No Deadline Book",
                pages: 300,
                queued: true,
                deadline: nil
            ),
        ]

        // At 09:00, fireDate for 2026-02-11 09:00 <= now (09:00), so Today Film is skipped.
        let plannedAt0900 = DeadlineReminderScheduler.plannedNotifications(
            items: items,
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "09:00"),
            today: today,
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(plannedAt0900.map(\.itemID), [queuedFutureID])

        // At 10:00, Today Film (2026-02-11 10:00 > 09:00) is also included!
        let plannedAt1000 = DeadlineReminderScheduler.plannedNotifications(
            items: items,
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "10:00"),
            today: today,
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(Set(plannedAt1000.map(\.itemID)), [queuedFutureID, queuedSameDayFutureFireID])

        // Invalid time falls back to 09:00
        let invalidTimePlanned = DeadlineReminderScheduler.plannedNotifications(
            items: items,
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "25:99"),
            today: today,
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(invalidTimePlanned.map(\.itemID), [queuedFutureID])
        let first = try XCTUnwrap(invalidTimePlanned.first)
        XCTAssertEqual(first.fireDateComponents.hour, 9)
        XCTAssertEqual(first.fireDateComponents.minute, 0)
    }

    // MARK: - Slice 3: NotificationCenterClient seam and reconcile

    func testReconcileSchedulesReschedulesAndCancelsWithoutTouchingUnrelatedIdentifiers() async throws {
        let client = MockNotificationCenterClient(
            authorizationGranted: true,
            initialPendingIdentifiers: [
                "cairn.deadline.00000000-0000-0000-0000-000000000999",
                "com.other.unrelated.reminder",
            ]
        )
        let scheduler = DeadlineReminderScheduler(client: client, calendar: utcCalendar)

        let bookID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        var book = makeBook(
            id: bookID,
            title: "Dune",
            pages: 600,
            deadline: Deadline(date: calendarDate(2026, 3, 20), note: "sci-fi club")
        )
        let today = calendarDate(2026, 1, 10)
        let now = utcDate(2026, 1, 10, hour: 8, minute: 0)

        // 1. Initial reconcile requests auth, removes stale cairn.deadline.*, adds Dune, leaves unrelated ID.
        // 600 pages / 30 = 20 + 3 slack = 23 days before Mar 20 -> Feb 25.
        try await scheduler.reconcile(
            items: [book],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "09:00"),
            today: today,
            now: now
        )

        XCTAssertEqual(client.authorizationRequestCountSnapshot, 1)
        XCTAssertEqual(Set(client.pendingIdentifiersSnapshot), [
            "com.other.unrelated.reminder",
            "cairn.deadline.\(bookID.uuidString)",
        ])
        let added1 = client.addedNotification(for: "cairn.deadline.\(bookID.uuidString)")
        XCTAssertEqual(added1?.fireDateComponents.month, 2)
        XCTAssertEqual(added1?.fireDateComponents.day, 25)
        XCTAssertEqual(added1?.fireDateComponents.hour, 9)
        XCTAssertEqual(added1?.body, "Start Dune today to finish by 20 Mar (sci-fi club)")

        // 2. Reschedule when deadline, pace, and reminder time change.
        // 600 pages / 60 = 10 + 3 slack = 13 days before Mar 25 -> Mar 12 at 18:15.
        book.deadline = Deadline(date: calendarDate(2026, 3, 25), note: "moved")
        try await scheduler.reconcile(
            items: [book],
            pace: PaceSettings(pagesPerDay: 60, episodesPerDay: 1, lessonsPerTwoDays: 1),
            settings: DeadlineReminderSettings(enabled: true, time: "18:15"),
            today: today,
            now: now
        )

        let added2 = client.addedNotification(for: "cairn.deadline.\(bookID.uuidString)")
        XCTAssertEqual(added2?.fireDateComponents.month, 3)
        XCTAssertEqual(added2?.fireDateComponents.day, 12)
        XCTAssertEqual(added2?.fireDateComponents.hour, 18)
        XCTAssertEqual(added2?.fireDateComponents.minute, 15)
        XCTAssertEqual(added2?.body, "Start Dune today to finish by 25 Mar (moved)")

        // 3. Clearing deadline cancels cairn.deadline.* without touching unrelated IDs or requesting auth.
        book.deadline = nil
        try await scheduler.reconcile(
            items: [book],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "18:15"),
            today: today,
            now: now
        )
        XCTAssertEqual(client.pendingIdentifiersSnapshot, ["com.other.unrelated.reminder"])
        XCTAssertEqual(client.authorizationRequestCountSnapshot, 2)

        // 4. Re-add deadline, then disable reminders toggle -> cancels all cairn.deadline.* without touching unrelated IDs.
        book.deadline = Deadline(date: calendarDate(2026, 3, 25), note: nil)
        try await scheduler.reconcile(
            items: [book],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: true, time: "09:00"),
            today: today,
            now: now
        )
        XCTAssertEqual(client.pendingIdentifiersSnapshot.count, 2)

        try await scheduler.reconcile(
            items: [book],
            pace: .default,
            settings: DeadlineReminderSettings(enabled: false, time: "09:00"),
            today: today,
            now: now
        )
        XCTAssertEqual(client.pendingIdentifiersSnapshot, ["com.other.unrelated.reminder"])
    }

    func testReconcileWhenAuthorizationDeniedClearsStaleCairnNotificationsAndAddsNone() async throws {
        let client = MockNotificationCenterClient(
            authorizationGranted: false,
            initialPendingIdentifiers: [
                "cairn.deadline.11111111-1111-1111-1111-111111111111",
                "com.other.keep",
            ]
        )
        let scheduler = DeadlineReminderScheduler(client: client, calendar: utcCalendar)

        let book = makeBook(
            title: "Denied Book",
            pages: 300,
            deadline: Deadline(date: calendarDate(2026, 3, 1))
        )

        let scheduled = try await scheduler.reconcile(
            items: [book],
            pace: .default,
            settings: .default,
            today: calendarDate(2026, 1, 10),
            now: utcDate(2026, 1, 10, hour: 8, minute: 0)
        )

        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(client.pendingIdentifiersSnapshot, ["com.other.keep"])
        XCTAssertEqual(client.addedCountSnapshot, 0)
    }

    func testReconcileWithNoPlannedNotificationsDoesNotRequestAuthorization() async throws {
        let client = MockNotificationCenterClient(authorizationGranted: true)
        let scheduler = DeadlineReminderScheduler(client: client, calendar: utcCalendar)

        let scheduled = try await scheduler.reconcile(
            items: [],
            pace: .default,
            settings: .default,
            today: calendarDate(2026, 1, 10),
            now: utcDate(2026, 1, 10, hour: 8, minute: 0)
        )

        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(client.authorizationRequestCountSnapshot, 0)
    }

    func testExtractsItemIDFromUserInfoAndFormatsTime() {
        let id = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        XCTAssertEqual(
            ScheduledDeadlineNotification.itemID(fromUserInfo: ["itemID": id.uuidString]),
            id
        )
        XCTAssertNil(ScheduledDeadlineNotification.itemID(fromUserInfo: ["itemID": "not-a-uuid"]))
        XCTAssertNil(ScheduledDeadlineNotification.itemID(fromUserInfo: [:]))

        XCTAssertEqual(DeadlineReminderScheduler.formatTime(hour: 9, minute: 5), "09:05")
        XCTAssertEqual(DeadlineReminderScheduler.formatTime(hour: 25, minute: -3), "09:00")
    }

    func testOverlappingReconcilesApplyInCallOrderSoClearingDeadlineStillCancels() async throws {
        let client = GatedNotificationCenterClient()
        let scheduler = DeadlineReminderScheduler(client: client, calendar: utcCalendar)
        let bookID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        var book = makeBook(id: bookID, title: "Dune", pages: 600,
                            deadline: Deadline(date: calendarDate(2026, 3, 20)))
        let today = calendarDate(2026, 1, 10)
        let now = utcDate(2026, 1, 10, hour: 8, minute: 0)

        // First reconcile (deadline set) is held at the authorisation prompt.
        let withDeadline = [book]
        let first = Task {
            try await scheduler.reconcile(items: withDeadline, today: today, now: now)
        }
        await client.waitUntilAuthorizationRequested()

        // Second reconcile (deadline cleared) is called while the first is still in flight.
        book.deadline = nil
        let withoutDeadline = [book]
        let second = Task {
            try await scheduler.reconcile(items: withoutDeadline, today: today, now: now)
        }
        await client.waitForPendingReads(2, timeout: 0.3)

        client.releaseAuthorization()
        _ = try await first.value
        _ = try await second.value

        XCTAssertEqual(client.pendingIdentifiersSnapshot, [])
    }

    private func tryUnwrap<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) -> T {
        if let value { return value }
        XCTFail("Unexpected nil value", file: file, line: line)
        fatalError("Unreachable")
    }
}

private final class MockNotificationCenterClient: NotificationCenterClient, @unchecked Sendable {
    private let lock = NSLock()
    private let authorizationGranted: Bool
    private var pendingIDs: [String]
    private(set) var requestAuthorizationCount = 0
    private(set) var addedByIdentifier: [String: ScheduledDeadlineNotification] = [:]

    init(authorizationGranted: Bool = true, initialPendingIdentifiers: [String] = []) {
        self.authorizationGranted = authorizationGranted
        self.pendingIDs = initialPendingIdentifiers
    }

    var pendingIdentifiersSnapshot: [String] {
        lock.lock()
        defer { lock.unlock() }
        return pendingIDs
    }

    var authorizationRequestCountSnapshot: Int {
        lock.lock()
        defer { lock.unlock() }
        return requestAuthorizationCount
    }

    var addedCountSnapshot: Int {
        lock.lock()
        defer { lock.unlock() }
        return addedByIdentifier.count
    }

    func addedNotification(for identifier: String) -> ScheduledDeadlineNotification? {
        lock.lock()
        defer { lock.unlock() }
        return addedByIdentifier[identifier]
    }

    func requestAuthorization() async throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        requestAuthorizationCount += 1
        return authorizationGranted
    }

    func pendingNotificationIdentifiers() async -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return pendingIDs
    }

    func add(_ request: ScheduledDeadlineNotification) async throws {
        lock.lock()
        defer { lock.unlock() }
        pendingIDs.removeAll { $0 == request.identifier }
        pendingIDs.append(request.identifier)
        addedByIdentifier[request.identifier] = request
    }

    func removePending(identifiers: [String]) {
        lock.lock()
        defer { lock.unlock() }
        let removeSet = Set(identifiers)
        pendingIDs.removeAll { removeSet.contains($0) }
        for id in removeSet {
            addedByIdentifier.removeValue(forKey: id)
        }
    }
}

/// Holds `requestAuthorization()` until released, so a test can overlap two reconciles.
private final class GatedNotificationCenterClient: NotificationCenterClient, @unchecked Sendable {
    private let lock = NSLock()
    private var pendingIDs: [String] = []
    private var pendingReads = 0
    private var authorizationRequested = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var pendingIdentifiersSnapshot: [String] {
        lock.withLock { pendingIDs }
    }

    func waitUntilAuthorizationRequested() async {
        while !lock.withLock({ authorizationRequested }) {
            await Task.yield()
        }
    }

    /// Waits until `count` pending reads have happened, or the timeout passes.
    func waitForPendingReads(_ count: Int, timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        while lock.withLock({ pendingReads }) < count, Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    func releaseAuthorization() {
        let toResume: [CheckedContinuation<Void, Never>] = lock.withLock {
            released = true
            let current = waiters
            waiters = []
            return current
        }
        toResume.forEach { $0.resume() }
    }

    func requestAuthorization() async throws -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow: Bool = lock.withLock {
                authorizationRequested = true
                if released { return true }
                waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
        return true
    }

    func pendingNotificationIdentifiers() async -> [String] {
        lock.withLock {
            pendingReads += 1
            return pendingIDs
        }
    }

    func add(_ request: ScheduledDeadlineNotification) async throws {
        lock.withLock {
            pendingIDs.removeAll { $0 == request.identifier }
            pendingIDs.append(request.identifier)
        }
    }

    func removePending(identifiers: [String]) {
        let removeSet = Set(identifiers)
        lock.withLock {
            pendingIDs.removeAll { removeSet.contains($0) }
        }
    }
}
