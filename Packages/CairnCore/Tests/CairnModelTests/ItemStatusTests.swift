import XCTest
@testable import CairnModel

final class ItemStatusTests: XCTestCase {
    private let fixedDate = CalendarDate(year: 2026, month: 11, day: 24)

    func testNoAttemptsDerivesQueued() {
        let item = Item(type: .book, title: "Dune", added: fixedDate)
        XCTAssertEqual(item.status, .queued)
    }

    func testOpenAttemptNotPausedDerivesInProgress() {
        let attempt = Attempt(
            start: .day(CalendarDate(year: 2026, month: 11, day: 20)),
            origin: .cairn
        )
        let item = Item(type: .book, title: "Dune", added: fixedDate, attempts: [attempt])
        XCTAssertEqual(item.status, .inProgress)
    }

    func testOpenAttemptPausedDerivesPaused() {
        let attempt = Attempt(
            start: .day(CalendarDate(year: 2026, month: 11, day: 20)),
            paused: true,
            origin: .cairn
        )
        let item = Item(type: .book, title: "Dune", added: fixedDate, attempts: [attempt])
        XCTAssertEqual(item.status, .paused)
    }

    func testLatestAttemptFinishedDerivesDone() {
        let attempt = Attempt(
            start: .unknown,
            end: .month(year: 2015, month: 6),
            outcome: .finished,
            origin: .goodreads
        )
        let item = Item(type: .book, title: "Dune", added: fixedDate, attempts: [attempt])
        XCTAssertEqual(item.status, .done)
    }

    func testLatestAttemptDroppedDerivesDropped() {
        let attempt = Attempt(
            start: .day(CalendarDate(year: 2026, month: 10, day: 1)),
            end: .day(CalendarDate(year: 2026, month: 10, day: 15)),
            outcome: .dropped,
            progress: .page(120),
            origin: .cairn
        )
        let item = Item(type: .book, title: "Dune", added: fixedDate, attempts: [attempt])
        XCTAssertEqual(item.status, .dropped)
    }

    func testQueuedFlagOverridesDoneOrDropped() {
        let finished = Attempt(start: .unknown, end: .year(year: 2020), outcome: .finished, origin: .cairn)
        let doneRequeued = Item(type: .book, title: "Dune", added: fixedDate, queued: true, attempts: [finished])
        XCTAssertEqual(doneRequeued.status, .queued)

        let dropped = Attempt(start: .unknown, end: .year(year: 2021), outcome: .dropped, origin: .cairn)
        let droppedRequeued = Item(type: .film, title: "Heat", added: fixedDate, queued: true, attempts: [dropped])
        XCTAssertEqual(droppedRequeued.status, .queued)

        let open = Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), paused: false, origin: .cairn)
        let openQueued = Item(type: .book, title: "Dune", added: fixedDate, queued: true, attempts: [open])
        XCTAssertEqual(openQueued.status, .queued)

        let paused = Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), paused: true, origin: .cairn)
        let pausedQueued = Item(type: .book, title: "Dune", added: fixedDate, queued: true, attempts: [paused])
        XCTAssertEqual(pausedQueued.status, .queued)
    }

    func testMultipleAttemptsUseLatestAttempt() {
        let first = Attempt(start: .unknown, end: .year(year: 2015), outcome: .finished, origin: .goodreads)
        let second = Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), format: .audiobook, origin: .cairn)
        let rereading = Item(type: .book, title: "Dune", added: fixedDate, attempts: [first, second])
        XCTAssertEqual(rereading.status, .inProgress)

        let thirdDropped = Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), end: .day(CalendarDate(year: 2026, month: 11, day: 24)), outcome: .dropped, origin: .cairn)
        let droppedAfterFinished = Item(type: .book, title: "Dune", added: fixedDate, attempts: [first, thirdDropped])
        XCTAssertEqual(droppedAfterFinished.status, .dropped)
    }

    func testItemTypeFolderNamesAndDisplayNames() {
        XCTAssertEqual(ItemType.book.folderName, "Books")
        XCTAssertEqual(ItemType.film.folderName, "Films")
        XCTAssertEqual(ItemType.series.folderName, "Series")
        XCTAssertEqual(ItemType.album.folderName, "Albums")
        XCTAssertEqual(ItemType.podcast.folderName, "Podcasts")
        XCTAssertEqual(ItemType.course.folderName, "Courses")
    }
}
