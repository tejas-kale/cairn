import XCTest
@testable import CairnModel
@testable import CairnSessions

/// Missed sessions, amount per session and Push and Add (spec-v2 §4), against the mockups' calendar
/// on Friday 11 December 2026 at 19:42.
final class SessionNeedsTests: XCTestCase {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private let karamazovID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let severanceID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!

    private var now: Date { date(11, 19, 42) }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func karamazov(page: Int = 312, loggedAt: Date? = nil) -> Item {
        Item(
            id: karamazovID,
            type: .book,
            title: "The Brothers Karamazov",
            length: ItemLength(value: 796, unit: .pages),
            added: CalendarDate(year: 2026, month: 11, day: 1),
            deadline: Deadline(date: CalendarDate(year: 2026, month: 12, day: 30), note: "book club"),
            attempts: [Attempt(start: .day(year: 2026, month: 11, day: 20), progress: .page(page), progressLogged: loggedAt)]
        )
    }

    /// Karamazov sessions on Thu 10 (missed), Fri 11 and Sun 13 at 21:00; Severance on Mon 14;
    /// Saturday dinner 18:30–22:30; a Wednesday dentist appointment.
    private func mockupCalendar() async throws -> InMemoryCalendarClient {
        let client = InMemoryCalendarClient(
            access: .full,
            calendars: [
                CalendarRecord(
                    id: "personal",
                    title: "Personal",
                    color: nil,
                    allowsContentModifications: true,
                    isDefaultForNewEvents: true
                ),
            ]
        )
        for day in [10, 11, 13] {
            try await add(client, item: karamazovID, title: "Read: The Brothers Karamazov", start: date(day, 21))
        }
        try await add(client, item: severanceID, title: "Watch: Severance", start: date(14, 21))
        _ = try await client.addEvent(CalendarEventDraft(
            calendarID: "personal", title: "Dinner", start: date(12, 18, 30), end: date(12, 22, 30), url: nil
        ))
        _ = try await client.addEvent(CalendarEventDraft(
            calendarID: "personal", title: "Dentist", start: date(16, 10), end: date(16, 11), url: nil
        ))
        return client
    }

    private func add(_ client: InMemoryCalendarClient, item: UUID, title: String, start: Date) async throws {
        _ = try await client.addEvent(CalendarEventDraft(
            calendarID: "personal",
            title: title,
            start: start,
            end: start.addingTimeInterval(90 * 60),
            url: SessionLink.url(for: item)
        ))
    }

    private func planner(_ client: InMemoryCalendarClient) -> SessionPlanner {
        SessionPlanner(client: client, calendar: utc, now: now)
    }

    // MARK: - Missed sessions

    func testASessionThatEndedWithNoProgressSinceItStartedIsMissed() async throws {
        let planner = planner(try await mockupCalendar())

        let missed = try await planner.missedSessions(for: karamazov())

        XCTAssertEqual(missed.map(\.start), [date(10, 21)])
    }

    func testProgressLoggedAfterTheSessionStartedClearsIt() async throws {
        let planner = planner(try await mockupCalendar())

        let duringSession = try await planner.missedSessions(for: karamazov(loggedAt: date(10, 21, 40)))
        XCTAssertEqual(duringSession, [])

        let beforeSession = try await planner.missedSessions(for: karamazov(loggedAt: date(10, 18)))
        XCTAssertEqual(beforeSession.map(\.start), [date(10, 21)])
    }

    func testOnlyOpenItemsAndSessionsFromTheLastWeekCanBeMissed() {
        let old = Session(id: "old", itemID: karamazovID, title: "", start: date(1, 21), end: date(1, 22), calendarID: "p")
        let recent = Session(id: "recent", itemID: karamazovID, title: "", start: date(9, 21), end: date(9, 22), calendarID: "p")
        let running = Session(id: "now", itemID: karamazovID, title: "", start: date(11, 19), end: date(11, 20), calendarID: "p")

        XCTAssertEqual(
            SessionPlanner.missedSessions([old, recent, running], item: karamazov(), now: now, calendar: utc).map(\.id),
            ["recent"]
        )

        var finished = karamazov()
        try? finished.finish(on: .day(year: 2026, month: 12, day: 10))
        XCTAssertEqual(SessionPlanner.missedSessions([recent], item: finished, now: now, calendar: utc), [])
    }

    // MARK: - Sessions needed and Push and Add

    func testTheMockupsPushNeedsElevenSessionsWithTwoBookedSoNineMoreAreAdded() async throws {
        let client = try await mockupCalendar()
        let planner = planner(client)
        let settings = SessionSettings.default
        let pushTo = CalendarDate(year: 2026, month: 12, day: 31)

        let found = try await planner.sessionsNeeded(for: karamazov(), settings: settings, before: pushTo)
        let needs = try XCTUnwrap(found)

        XCTAssertEqual(needs, SessionsNeeded(needed: 11, booked: 2))
        XCTAssertEqual(needs.more, 9)
        XCTAssertEqual(
            needs.sentence(amount: 45, unit: SessionNeeds.unitName(for: karamazov(), amount: 45)),
            "At 45 pages a session that's 11 sessions. 2 are booked; booked sessions stay where they are."
        )

        let added = try await planner.addSessions(count: needs.more, for: karamazov(), length: 90 * 60, calendarID: "personal")

        // Saturday has dinner, Sunday a session and Monday Severance, so the first free evening is Tue 15.
        XCTAssertEqual(added.map(\.start), (15...23).map { date($0, 21) })
        XCTAssertTrue(added.allSatisfy { $0.title == "Read: The Brothers Karamazov" && $0.itemID == karamazovID })
        let after = try await planner.sessionsNeeded(for: karamazov(), settings: settings, before: pushTo)
        XCTAssertEqual(after?.more, 0)
    }

    func testSessionsOnTheDeadlineDayCountAsBookedButLaterOnesDoNot() async throws {
        let client = try await mockupCalendar()
        let planner = planner(client)

        let byThe13th = try await planner.sessionsBooked(for: karamazovID, before: CalendarDate(year: 2026, month: 12, day: 13))
        let byThe12th = try await planner.sessionsBooked(for: karamazovID, before: CalendarDate(year: 2026, month: 12, day: 12))

        XCTAssertEqual(byThe13th, 2)
        XCTAssertEqual(byThe12th, 1)
    }

    func testAmountPerSessionFollowsTheTypeAndFilmsAndAlbumsAreOneSession() {
        let settings = SessionSettings(pagesPerSession: 50, episodesPerSession: 3, lessonsPerSession: 2)
        let podcast = Item(type: .podcast, title: "Hardcore History", length: ItemLength(value: 9, unit: .episodes))
        let film = Item(type: .film, title: "Stalker")
        let noLength = Item(type: .course, title: "Practical Deep Learning")

        XCTAssertEqual(SessionNeeds.amountPerSession(for: karamazov(), settings: settings), 50)
        XCTAssertEqual(SessionNeeds.amountPerSession(for: podcast, settings: settings), 3)
        XCTAssertEqual(SessionNeeds.sessionsToFinish(podcast, settings: settings), 3)
        XCTAssertEqual(SessionNeeds.sessionsToFinish(film, settings: settings), 1)
        XCTAssertNil(SessionNeeds.sessionsToFinish(noLength, settings: settings))
    }

    func testAmountPerSessionDefaultsAndRoundTripsThroughCairnYAML() throws {
        XCTAssertEqual(SessionSettings.default.pagesPerSession, 45)
        XCTAssertEqual(SessionSettings.default.episodesPerSession, 2)
        XCTAssertEqual(SessionSettings.default.lessonsPerSession, 1)

        var config = CairnConfig.default
        config.sessions.pagesPerSession = 60
        config.sessions.episodesPerSession = 3
        config.sessions.lessonsPerSession = 2
        let yaml = CairnConfigCodec.encode(config)
        XCTAssertTrue(yaml.contains("  pages_per_session: 60"), yaml)
        XCTAssertEqual(try CairnConfigCodec.decode(yaml), config)
    }
}
