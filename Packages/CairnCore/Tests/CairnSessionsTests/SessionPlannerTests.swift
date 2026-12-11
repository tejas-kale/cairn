import XCTest
@testable import CairnModel
@testable import CairnSessions

/// Planner behavior against the in-memory calendar. Expected times are the spec and the
/// 11 December 2026 mockup, not values recomputed the way the planner does.
final class SessionPlannerTests: XCTestCase {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()

    /// Friday 11 December 2026, 19:42 — the mockup's "now".
    private var now: Date { date(2026, 12, 11, 19, 42) }

    func testSessionTitleUsesTheVerbForEachItemType() {
        XCTAssertEqual(SessionTitle.make(type: .book, title: "The Brothers Karamazov"), "Read: The Brothers Karamazov")
        XCTAssertEqual(SessionTitle.make(type: .film, title: "Stalker"), "Watch: Stalker")
        XCTAssertEqual(SessionTitle.make(type: .series, title: "Severance"), "Watch: Severance")
        XCTAssertEqual(SessionTitle.make(type: .album, title: "Blue"), "Listen: Blue")
        XCTAssertEqual(SessionTitle.make(type: .podcast, title: "Hardcore History"), "Listen: Hardcore History")
        XCTAssertEqual(SessionTitle.make(type: .course, title: "Practical Deep Learning"), "Study: Practical Deep Learning")
    }

    func testFakeCalendarAsksForFullAccessAndListsCalendars() async throws {
        let undecided = makeClient(access: .notDetermined)
        let before = await undecided.authorizationStatus()
        XCTAssertEqual(before, .notDetermined)
        let granted = try await undecided.requestFullAccess()
        XCTAssertTrue(granted)
        let after = await undecided.authorizationStatus()
        XCTAssertEqual(after, .full)
        let calendars = try await undecided.listCalendars()
        XCTAssertEqual(calendars.map(\.title), ["Personal"])
        XCTAssertEqual(calendars.first?.isDefaultForNewEvents, true)

        let denied = InMemoryCalendarClient(access: .denied, calendars: [])
        let deniedGrant = try await denied.requestFullAccess()
        XCTAssertFalse(deniedGrant)
        let deniedStatus = await denied.authorizationStatus()
        XCTAssertEqual(deniedStatus, .denied)
        do {
            _ = try await denied.listCalendars()
            XCTFail("A denied calendar should not list calendars")
        } catch let error as CalendarClientError {
            XCTAssertEqual(error, .accessDenied)
        }
        do {
            _ = try await denied.listEvents(from: Date(timeIntervalSince1970: 0), to: Date())
            XCTFail("A denied calendar should not list events")
        } catch let error as CalendarClientError {
            XCTAssertEqual(error, .accessDenied)
        }
    }

    func testPlannerFindsSessionsByItemLinkAndIgnoresOtherEvents() async throws {
        let fixture = try await mockup()
        let december = try await fixture.planner.sessions(
            for: fixture.karamazov,
            from: date(2026, 12, 1, 0, 0),
            to: date(2026, 12, 31, 0, 0)
        )
        XCTAssertEqual(december.map(\.start), [
            date(2026, 12, 10, 21, 0),
            date(2026, 12, 11, 21, 0),
            date(2026, 12, 13, 21, 0),
        ])
        XCTAssertTrue(december.allSatisfy { $0.itemID == fixture.karamazov })
        XCTAssertFalse(december.contains { $0.title == "Dinner" || $0.title == "Dentist" })

        let upcoming = try await fixture.planner.upcomingSessions(for: fixture.karamazov)
        XCTAssertEqual(upcoming.map(\.start), [
            date(2026, 12, 11, 21, 0),
            date(2026, 12, 13, 21, 0),
        ])

        let severance = try await fixture.planner.upcomingSessions(for: fixture.severance)
        XCTAssertEqual(severance.map(\.title), ["Watch: Severance"])
        XCTAssertEqual(severance.map(\.start), [date(2026, 12, 14, 21, 0)])
    }

    func testUsualTimeIsTheMostCommonRecentStart() async throws {
        let client = makeClient()
        let item = UUID()
        for day in [1, 2, 3] {
            try await add(client, item: item, title: "Read: Early", start: date(2026, 12, day, 20, 15), minutes: 90)
        }
        try await add(client, item: item, title: "Read: Late", start: date(2026, 12, 4, 21, 0), minutes: 90)

        let usual = try await makePlanner(client).usualTime()
        XCTAssertEqual(usual.time, clock(20, 15))
        XCTAssertTrue(usual.isLearned)
    }

    func testUsualTimeBreaksATieByTheLaterSession() async throws {
        let client = makeClient()
        let item = UUID()
        try await add(client, item: item, title: "Read: A", start: date(2026, 12, 1, 19, 0), minutes: 60)
        try await add(client, item: item, title: "Read: A", start: date(2026, 12, 2, 19, 0), minutes: 60)
        try await add(client, item: item, title: "Read: B", start: date(2026, 12, 5, 22, 30), minutes: 60)
        try await add(client, item: item, title: "Read: B", start: date(2026, 12, 7, 22, 30), minutes: 60)

        let usual = try await makePlanner(client).usualTime()
        XCTAssertEqual(usual.time, clock(22, 30))
        XCTAssertTrue(usual.isLearned)
    }

    func testUsualTimeIgnoresSessionsOlderThanAYear() async throws {
        let client = makeClient()
        let item = UUID()
        for _ in 0..<5 {
            try await add(client, item: item, title: "Read: Old", start: date(2024, 6, 1, 18, 0), minutes: 60)
        }
        try await add(client, item: item, title: "Read: Now", start: date(2026, 12, 8, 20, 15), minutes: 60)
        try await add(client, item: item, title: "Read: Now", start: date(2026, 12, 9, 20, 15), minutes: 60)

        let usual = try await makePlanner(client).usualTime()
        XCTAssertEqual(usual.time, clock(20, 15))
    }

    func testUsualTimeIgnoresSessionsThatHaveNotStarted() async throws {
        // Two past sessions at 20:15. Five later ones at 18:00 have not started, so they
        // must not become the usual time.
        let client = makeClient()
        let item = UUID()
        try await add(client, item: item, title: "Read: Past", start: date(2026, 12, 8, 20, 15), minutes: 60)
        try await add(client, item: item, title: "Read: Past", start: date(2026, 12, 9, 20, 15), minutes: 60)
        for day in 12...16 {
            try await add(client, item: item, title: "Read: Later", start: date(2026, 12, day, 18, 0), minutes: 60)
        }
        let usual = try await makePlanner(client).usualTime()
        XCTAssertEqual(usual.time, clock(20, 15))
        XCTAssertTrue(usual.isLearned)
    }

    func testUsualTimeUsesTheLatestThirtySessionsWhenHistoryIsLonger() async throws {
        // 16 older sessions at 18:00 and 15 newer ones at 22:00. Counting every session
        // would pick 18:00. The latest 30 are 15 and 15, so the later habit wins.
        let client = makeClient()
        let item = UUID()
        for offset in -31 ... -16 {
            try await add(client, item: item, title: "Read: Old", start: days(offset, 18, 0), minutes: 60)
        }
        for offset in -15 ... -1 {
            try await add(client, item: item, title: "Read: New", start: days(offset, 22, 0), minutes: 60)
        }
        let usual = try await makePlanner(client).usualTime()
        XCTAssertEqual(usual.time, clock(22, 0))
        XCTAssertTrue(usual.isLearned)
    }

    func testUsualTimeFallsBackTo2100WhenThereIsNoHistory() async throws {
        let empty = try await makePlanner(makeClient()).usualTime()
        XCTAssertEqual(empty.time, clock(21, 0))
        XCTAssertFalse(empty.isLearned)

        let custom = try await makePlanner(makeClient(), fallback: clock(18, 45)).usualTime()
        XCTAssertEqual(custom.time, clock(18, 45))
        XCTAssertFalse(custom.isLearned)
    }

    func testNextFreeEveningSkipsSaturdayDinnerAndBookedSessions() async throws {
        // Mockup: Friday 11 Dec 2026, 19:42. Sessions at 21:00 on Thu, Fri, Sun and Mon.
        // Saturday dinner 18:30–22:30. The fallback is 18:00 so Tuesday 21:00 has to be learned.
        let fixture = try await mockup(fallback: clock(18, 0))
        let next = try await fixture.planner.nextFreeEvening(length: 90 * 60)
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: next)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 12)
        XCTAssertEqual(parts.day, 15)
        XCTAssertEqual(parts.hour, 21)
        XCTAssertEqual(parts.minute, 0)
        XCTAssertEqual(parts.weekday, 3) // Tuesday
    }

    func testNextFreeEveningStartsTomorrow() async throws {
        let next = try await makePlanner(makeClient()).nextFreeEvening(length: 90 * 60)
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute], from: next)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 12)
        XCTAssertEqual(parts.day, 12)
        XCTAssertEqual(parts.hour, 21)
        XCTAssertEqual(parts.minute, 0)
    }

    func testNextFreeEveningCanUseTheSlotOfTheSessionBeingMoved() async throws {
        // Thursday has already started, so 21:00 is learned instead of the 18:00 fallback.
        // Saturday's session is the one being moved, so it must not block its own slot.
        let client = makeClient()
        let item = UUID()
        try await add(client, item: item, title: "Read: Thursday", start: date(2026, 12, 10, 21, 0), minutes: 90)
        let saturday = try await add(
            client,
            item: item,
            title: "Read: Saturday",
            start: date(2026, 12, 12, 21, 0),
            minutes: 90
        )
        let planner = makePlanner(client, fallback: clock(18, 0))

        let blocked = try await planner.nextFreeEvening(length: 90 * 60)
        XCTAssertEqual(utc.component(.month, from: blocked), 12)
        XCTAssertEqual(utc.component(.day, from: blocked), 13)
        XCTAssertEqual(utc.component(.hour, from: blocked), 21)
        XCTAssertEqual(utc.component(.minute, from: blocked), 0)

        let freed = try await planner.nextFreeEvening(length: 90 * 60, ignoring: saturday.id)
        XCTAssertEqual(utc.component(.month, from: freed), 12)
        XCTAssertEqual(utc.component(.day, from: freed), 12)
        XCTAssertEqual(utc.component(.hour, from: freed), 21)
        XCTAssertEqual(utc.component(.minute, from: freed), 0)
    }

    func testClashNamesTheOverlappingEvent() async throws {
        let fixture = try await mockup()
        let planner = fixture.planner
        let saturday = date(2026, 12, 12, 21, 0)
        let saturdayClash = try await planner.clashingEventTitle(at: saturday, length: 90 * 60)
        XCTAssertEqual(saturdayClash, "Dinner")
        let sundayClash = try await planner.clashingEventTitle(
            at: date(2026, 12, 13, 21, 0),
            length: 90 * 60
        )
        XCTAssertEqual(sundayClash, "Read: The Brothers Karamazov")
        let tuesdayClash = try await planner.clashingEventTitle(
            at: date(2026, 12, 15, 21, 0),
            length: 90 * 60
        )
        XCTAssertNil(tuesdayClash)
        let dentistClash = try await planner.clashingEventTitle(
            at: date(2026, 12, 16, 10, 0),
            length: 60 * 60
        )
        XCTAssertEqual(dentistClash, "Dentist")

        // Touching at 21:00 is free. Two overlaps name the one that starts earlier.
        let client = makeClient()
        try await addPlain(client, title: "Ends at nine", start: date(2026, 12, 20, 18, 0), end: date(2026, 12, 20, 21, 0))
        try await addPlain(client, title: "Dinner", start: date(2026, 12, 21, 18, 30), end: date(2026, 12, 21, 22, 30))
        try await addPlain(client, title: "Concert", start: date(2026, 12, 21, 21, 0), end: date(2026, 12, 21, 23, 0))
        let named = makePlanner(client)
        let adjacent = try await named.clashingEventTitle(at: date(2026, 12, 20, 21, 0), length: 90 * 60)
        XCTAssertNil(adjacent)
        let earlier = try await named.clashingEventTitle(at: date(2026, 12, 21, 21, 0), length: 90 * 60)
        XCTAssertEqual(earlier, "Dinner")
    }

    func testTomorrowSameTimeKeepsTheSessionsClockTime() async throws {
        let planner = makePlanner(makeClient())
        let tomorrow = planner.tomorrowSameTime(as: date(2026, 12, 13, 21, 30))
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute], from: tomorrow)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 12)
        XCTAssertEqual(parts.day, 12)
        XCTAssertEqual(parts.hour, 21)
        XCTAssertEqual(parts.minute, 30)
    }

    func testAddMoveAndDeleteOnTheCalendarAreReflected() async throws {
        let client = makeClient()
        let item = UUID()
        let planner = makePlanner(client)
        let start = date(2026, 12, 15, 21, 0)
        let added = try await planner.addSession(
            itemID: item,
            type: .book,
            itemTitle: "The Brothers Karamazov",
            start: start,
            length: 90 * 60,
            calendarID: "personal"
        )
        XCTAssertEqual(added.title, "Read: The Brothers Karamazov")
        XCTAssertEqual(added.itemID, item)

        let stored = try await client.listEvents(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(60))
        XCTAssertEqual(stored.map(\.url), [SessionLink.url(for: item)])
        let upcomingIDs = try await planner.upcomingSessions(for: item).map(\.id)
        XCTAssertEqual(upcomingIDs, [added.id])

        // Calendar.app moves and deletes the event. Cairn has no other copy.
        let movedStart = date(2026, 12, 16, 20, 0)
        _ = try await client.moveEvent(id: added.id, start: movedStart, end: movedStart.addingTimeInterval(90 * 60))
        let moved = try await planner.upcomingSessions(for: item).map(\.start)
        XCTAssertEqual(moved, [movedStart])

        try await client.deleteEvent(id: added.id)
        let remaining = try await planner.upcomingSessions(for: item)
        XCTAssertEqual(remaining, [])
    }

    func testOpenInCalendarUsesTheEventIdentifierWhenItIsKnown() throws {
        let start = date(2026, 12, 12, 21, 0)
        let event = CalendarEvent(
            id: "event-id",
            calendarID: "personal",
            title: "Read: The Brothers Karamazov",
            start: start,
            end: start.addingTimeInterval(90 * 60),
            url: SessionLink.url(for: UUID()),
            calendarItemID: "ITEM-21"
        )
        let session = try XCTUnwrap(Session(event: event))
        let url = CalendarEventLink.url(calendarItemID: session.calendarItemID, start: session.start)
        XCTAssertEqual(url?.scheme, "ical")
        XCTAssertEqual(url?.host, "ekevent")
        XCTAssertEqual(url?.path, "/ITEM-21")
    }

    func testOpenInCalendarFallsBackToTheDateWithoutAnIdentifier() {
        let start = date(2026, 12, 12, 21, 0)
        let interval = Int(start.timeIntervalSinceReferenceDate)
        let missing = CalendarEventLink.url(calendarItemID: nil, start: start)
        let blank = CalendarEventLink.url(calendarItemID: "  ", start: start)
        XCTAssertEqual(missing?.absoluteString, "calshow:\(interval)")
        XCTAssertEqual(blank?.absoluteString, "calshow:\(interval)")
    }

    // MARK: - Fixtures

    private func clock(_ hour: Int, _ minute: Int) -> ClockTime {
        ClockTime(hour: hour, minute: minute)!
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func days(_ offset: Int, _ hour: Int, _ minute: Int) -> Date {
        utc.date(byAdding: .day, value: offset, to: date(2026, 12, 11, hour, minute))!
    }

    private func makePlanner(_ client: InMemoryCalendarClient, fallback: ClockTime = .fallback) -> SessionPlanner {
        SessionPlanner(client: client, calendar: utc, now: now, usualTimeFallback: fallback)
    }

    private func makeClient(access: CalendarAccess = .full) -> InMemoryCalendarClient {
        InMemoryCalendarClient(
            access: access,
            calendars: [
                CalendarRecord(
                    id: "personal",
                    title: "Personal",
                    color: CalendarColor(red: 0.204, green: 0.780, blue: 0.349),
                    allowsContentModifications: true,
                    isDefaultForNewEvents: true
                ),
            ]
        )
    }

    @discardableResult
    private func add(
        _ client: InMemoryCalendarClient,
        item: UUID,
        title: String,
        start: Date,
        minutes: Int
    ) async throws -> CalendarEvent {
        try await client.addEvent(
            CalendarEventDraft(
                calendarID: "personal",
                title: title,
                start: start,
                end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                url: SessionLink.url(for: item)
            )
        )
    }

    private func addPlain(_ client: InMemoryCalendarClient, title: String, start: Date, end: Date) async throws {
        _ = try await client.addEvent(
            CalendarEventDraft(calendarID: "personal", title: title, start: start, end: end, url: nil)
        )
    }

    private struct Mockup {
        var planner: SessionPlanner
        var karamazov: UUID
        var severance: UUID
    }

    /// The mockup's calendar on Friday 11 December 2026: Karamazov sessions, Severance on Monday,
    /// Saturday dinner, and a dentist appointment that is not a session.
    private func mockup(fallback: ClockTime = .fallback) async throws -> Mockup {
        let client = makeClient()
        let karamazov = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
        let severance = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
        try await add(client, item: karamazov, title: "Read: The Brothers Karamazov", start: date(2026, 12, 10, 21, 0), minutes: 90)
        try await add(client, item: karamazov, title: "Read: The Brothers Karamazov", start: date(2026, 12, 11, 21, 0), minutes: 90)
        try await add(client, item: karamazov, title: "Read: The Brothers Karamazov", start: date(2026, 12, 13, 21, 0), minutes: 90)
        try await add(client, item: severance, title: "Watch: Severance", start: date(2026, 12, 14, 21, 0), minutes: 90)
        try await addPlain(client, title: "Dinner", start: date(2026, 12, 12, 18, 30), end: date(2026, 12, 12, 22, 30))
        try await addPlain(client, title: "Dentist", start: date(2026, 12, 16, 10, 0), end: date(2026, 12, 16, 11, 0))
        return Mockup(planner: makePlanner(client, fallback: fallback), karamazov: karamazov, severance: severance)
    }
}
