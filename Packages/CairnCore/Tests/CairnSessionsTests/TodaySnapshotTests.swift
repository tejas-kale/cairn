import XCTest
@testable import CairnModel
@testable import CairnSessions

/// The Today snapshot (spec-v2 §5) for the mockups' demo on Friday 11 December 2026 at 19:42.
final class TodaySnapshotTests: XCTestCase {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private let karID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let sevID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
    private let faiID = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
    private let midID = UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!
    private let solID = UUID(uuidString: "EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE")!

    private var now: Date { date(11, 19, 42) }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func karamazov(page: Int = 312, loggedAt: Date? = nil) -> Item {
        Item(
            id: karID,
            type: .book,
            title: "The Brothers Karamazov",
            length: ItemLength(value: 796, unit: .pages),
            added: CalendarDate(year: 2026, month: 11, day: 1),
            deadline: Deadline(date: CalendarDate(year: 2026, month: 12, day: 30), note: "book club"),
            attempts: [Attempt(
                start: .day(year: 2026, month: 11, day: 20),
                progress: .page(page),
                progressLogged: loggedAt ?? date(9, 21, 10)
            )]
        )
    }

    private func demoItems(karamazov kar: Item? = nil) -> [Item] {
        [
            kar ?? karamazov(),
            Item(
                id: sevID,
                type: .series,
                title: "Severance",
                length: ItemLength(value: 10, unit: .episodes),
                added: CalendarDate(year: 2026, month: 11, day: 1),
                attempts: [Attempt(
                    start: .day(year: 2026, month: 12, day: 1),
                    progress: .seasonEpisode(season: 2, episode: 6),
                    progressLogged: date(10, 22)
                )]
            ),
            Item(
                id: faiID,
                type: .course,
                title: "Practical Deep Learning",
                length: ItemLength(value: 9, unit: .lessons),
                added: CalendarDate(year: 2026, month: 11, day: 1),
                deadline: Deadline(date: CalendarDate(year: 2027, month: 1, day: 31)),
                attempts: [Attempt(start: .day(year: 2026, month: 11, day: 2), progress: .lessons(4), progressLogged: date(8, 20))]
            ),
            Item(
                id: midID,
                type: .book,
                title: "Middlemarch",
                length: ItemLength(value: 880, unit: .pages),
                added: CalendarDate(year: 2026, month: 11, day: 1),
                queued: true,
                deadline: Deadline(date: CalendarDate(year: 2027, month: 1, day: 17), note: "book club")
            ),
            Item(
                id: solID,
                type: .book,
                title: "Solaris",
                length: ItemLength(value: 204, unit: .pages),
                added: CalendarDate(year: 2026, month: 10, day: 1),
                attempts: [Attempt(start: .day(year: 2026, month: 11, day: 1), paused: true, progress: .page(88))]
            ),
        ]
    }

    private func session(_ id: String, _ item: UUID, day: Int) -> Session {
        Session(id: id, itemID: item, title: "", start: date(day, 21), end: date(day, 22, 30), calendarID: "personal")
    }

    private var demoSessions: [Session] {
        [session("1", karID, day: 10), session("2", karID, day: 11), session("3", karID, day: 13), session("4", sevID, day: 14)]
    }

    private func build(_ items: [Item], nextFree: [String: Date] = [:]) -> TodaySnapshot {
        TodaySnapshot.build(
            items: items,
            sessions: demoSessions,
            pace: PaceSettings(pagesPerDay: 30, episodesPerDay: 1, lessonsPerTwoDays: 1),
            nextFreeEvenings: nextFree,
            now: now,
            calendar: utc
        )
    }

    func testTheDemoShowsTheNextSessionOneRowPerInProgressItemAndOneNeedsAttention() throws {
        let snapshot = build(demoItems())

        XCTAssertEqual(snapshot.nextSession?.id, "2")
        XCTAssertEqual(snapshot.laterSessions.map(\.id), ["3", "4"])
        XCTAssertEqual(snapshot.rows.map(\.title), ["Practical Deep Learning", "Severance", "The Brothers Karamazov"])
        XCTAssertEqual(snapshot.attentionCount, 1)

        let kar = try XCTUnwrap(snapshot.rows.first { $0.id == karID })
        XCTAssertEqual(kar.progressText, "Page 312 of 796")
        XCTAssertEqual(kar.position?.plusOne, 30)
        XCTAssertEqual(kar.status?.kind, .behind)
        XCTAssertEqual(kar.status?.text, "Behind: would finish 28 Dec, due 30 Dec · missed Thu 21:00")
        XCTAssertEqual(kar.action, .catchUp(missed: demoSessions[0], pushTo: CalendarDate(year: 2026, month: 12, day: 31)))

        let sev = try XCTUnwrap(snapshot.rows.first { $0.id == sevID })
        XCTAssertEqual(sev.progressText, "Season 2 episode 6")
        XCTAssertEqual(sev.position?.plusOne, 1)
        XCTAssertNil(sev.status)
        XCTAssertNil(sev.action)

        let fai = try XCTUnwrap(snapshot.rows.first { $0.id == faiID })
        XCTAssertEqual(fai.progressText, "Lesson 4 of 9")
        XCTAssertNil(fai.status)

        XCTAssertEqual(snapshot.startSoon.map(\.title), ["Middlemarch"])
        XCTAssertEqual(snapshot.startSoon.first?.startBy, CalendarDate(year: 2026, month: 12, day: 15))
    }

    func testPlusThirtyOnTheBehindBookClearsBothItsBehindStatusAndItsMissedSession() throws {
        let plus30 = karamazov(page: 342, loggedAt: now)

        let snapshot = build(demoItems(karamazov: plus30))

        let kar = try XCTUnwrap(snapshot.rows.first { $0.id == karID })
        XCTAssertNil(kar.status)
        XCTAssertNil(kar.action)
        XCTAssertEqual(snapshot.attentionCount, 0)
    }

    func testAnItemWithOnlyAMissedSessionOffersMoveToTheNextFreeEvening() throws {
        // Logged enough to be on time, but before Thursday's session.
        let onTime = karamazov(page: 400, loggedAt: date(10, 9))
        let nextFree = date(15, 21)

        let snapshot = build(demoItems(karamazov: onTime), nextFree: ["1": nextFree])

        let kar = try XCTUnwrap(snapshot.rows.first { $0.id == karID })
        XCTAssertEqual(kar.status, TodayStatus(kind: .missedSession, text: "Missed Thu 21:00 session"))
        XCTAssertEqual(kar.action, .move(demoSessions[0], to: nextFree))
        XCTAssertEqual(snapshot.attentionCount, 1)
    }
}
