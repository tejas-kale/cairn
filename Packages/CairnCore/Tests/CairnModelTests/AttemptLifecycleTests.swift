import XCTest
@testable import CairnModel

final class AttemptLifecycleTests: XCTestCase {
    private let today = CalendarDate(year: 2026, month: 11, day: 24)

    func testCompletionsEmptyWhenNoFinishedAttemptsOrSeasons() {
        let queued = Item(type: .book, title: "Dune", added: today)
        XCTAssertEqual(queued.completions, [])

        let openAndDropped = Item(
            type: .book,
            title: "Dune",
            added: today,
            attempts: [
                Attempt(start: .day(CalendarDate(year: 2026, month: 1, day: 1)), end: .day(CalendarDate(year: 2026, month: 1, day: 10)), outcome: .dropped, progress: .page(80), origin: .cairn),
                Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 1)), progress: .page(30), origin: .cairn),
            ]
        )
        XCTAssertEqual(openAndDropped.completions, [])
    }

    func testCompletionsIncludeFinishedAttemptsAndSeriesSeasonFinishes() {
        let book = Item(
            type: .book,
            title: "Dune",
            added: today,
            attempts: [
                Attempt(start: .unknown, end: .month(year: 2015, month: 6), outcome: .finished, format: .paper, origin: .goodreads),
                Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 1)), end: .day(CalendarDate(year: 2026, month: 11, day: 20)), outcome: .finished, format: .audiobook, origin: .cairn),
            ]
        )
        XCTAssertEqual(book.completions, [
            Completion(date: .month(year: 2015, month: 6), season: nil, format: .paper, origin: .goodreads),
            Completion(date: .day(CalendarDate(year: 2026, month: 11, day: 20)), season: nil, format: .audiobook, origin: .cairn),
        ])
        XCTAssertEqual(book.completions.map(\.precision), [.month, .day])

        let series = Item(
            type: .series,
            title: "Andor",
            boundedRun: true,
            added: today,
            attempts: [
                Attempt(
                    start: .day(CalendarDate(year: 2025, month: 1, day: 1)),
                    end: .day(CalendarDate(year: 2025, month: 6, day: 1)),
                    outcome: .finished,
                    seasons: [
                        SeasonFinish(season: 1, end: .year(year: 2023)),
                        SeasonFinish(season: 2, end: .day(CalendarDate(year: 2025, month: 6, day: 1))),
                    ],
                    origin: .cairn
                ),
            ]
        )
        XCTAssertEqual(series.completions, [
            Completion(date: .year(year: 2023), season: 1, format: nil, origin: .cairn),
            Completion(date: .day(CalendarDate(year: 2025, month: 6, day: 1)), season: 2, format: nil, origin: .cairn),
            Completion(date: .day(CalendarDate(year: 2025, month: 6, day: 1)), season: nil, format: nil, origin: .cairn),
        ])
    }

    func testStartAttemptClearsQueuedAndAppendsOpenAttemptWithFormat() throws {
        var book = Item(type: .book, title: "Dune", added: today, queued: true)
        try book.startAttempt(on: today, format: .audiobook)

        XCTAssertFalse(book.queued)
        XCTAssertEqual(book.status, .inProgress)
        XCTAssertEqual(book.attempts, [
            Attempt(
                start: .day(CalendarDate(year: 2026, month: 11, day: 24)),
                format: .audiobook,
                origin: .cairn
            ),
        ])
    }

    func testStartAttemptOnRequeuedDoneItemPreservesHistoryAndRejectsIfAlreadyOpen() throws {
        let prior = Attempt(start: .unknown, end: .year(year: 2020), outcome: .finished, format: .paper, origin: .goodreads)
        var book = Item(type: .book, title: "Dune", added: today, queued: true, attempts: [prior])

        try book.startAttempt(on: today, format: .ebook)
        XCTAssertFalse(book.queued)
        XCTAssertEqual(book.attempts.count, 2)
        XCTAssertEqual(book.status, .inProgress)

        XCTAssertThrowsError(try book.startAttempt(on: today, format: .paper)) { error in
            XCTAssertEqual(error as? AttemptError, .attemptAlreadyOpen)
        }
    }

    func testPauseAndResumeTogglePausedOnOpenAttempt() throws {
        var film = Item(type: .film, title: "Heat", added: today)
        XCTAssertThrowsError(try film.pause()) { error in
            XCTAssertEqual(error as? AttemptError, .noOpenAttempt)
        }
        XCTAssertThrowsError(try film.resume()) { error in
            XCTAssertEqual(error as? AttemptError, .noOpenAttempt)
        }

        try film.startAttempt(on: today)
        XCTAssertEqual(film.status, .inProgress)

        try film.pause()
        XCTAssertEqual(film.status, .paused)
        XCTAssertTrue(film.attempts[0].paused)

        try film.resume()
        XCTAssertEqual(film.status, .inProgress)
        XCTAssertFalse(film.attempts[0].paused)
    }

    func testLogProgressValidatesTypeUnitAndUpdatesOpenAttempt() throws {
        var book = Item(type: .book, title: "Dune", added: today)
        try book.startAttempt(on: today, format: .paper)
        try book.logProgress(.page(140))
        XCTAssertEqual(book.attempts[0].progress, .page(140))
        try book.logProgress(.percent(42.5))
        XCTAssertEqual(book.attempts[0].progress, .percent(42.5))
        try book.logProgress(.minutes(90))
        XCTAssertEqual(book.attempts[0].progress, .minutes(90))

        XCTAssertThrowsError(try book.logProgress(.episodes(3))) { error in
            XCTAssertEqual(error as? AttemptError, .unsupportedProgressUnit(.book))
        }

        var series = Item(type: .series, title: "Severance", added: today)
        try series.startAttempt(on: today)
        try series.logProgress(.seasonEpisode(season: 2, episode: 4))
        XCTAssertEqual(series.attempts[0].progress, .seasonEpisode(season: 2, episode: 4))

        var podcast = Item(type: .podcast, title: "In Our Time", added: today)
        try podcast.startAttempt(on: today)
        try podcast.logProgress(.episodes(12))
        XCTAssertEqual(podcast.attempts[0].progress, .episodes(12))

        var course = Item(type: .course, title: "CS50", added: today)
        try course.startAttempt(on: today)
        try course.logProgress(.lessons(5))
        XCTAssertEqual(course.attempts[0].progress, .lessons(5))

        var film = Item(type: .film, title: "Heat", added: today)
        try film.startAttempt(on: today)
        XCTAssertThrowsError(try film.logProgress(.minutes(40))) { error in
            XCTAssertEqual(error as? AttemptError, .unsupportedProgressUnit(.film))
        }

        var album = Item(type: .album, title: "Blue", added: today)
        try album.startAttempt(on: today)
        XCTAssertThrowsError(try album.logProgress(.minutes(15))) { error in
            XCTAssertEqual(error as? AttemptError, .unsupportedProgressUnit(.album))
        }
    }

    func testSeriesSeasonFinishAddsCompletionAndValidatesType() throws {
        var book = Item(type: .book, title: "Dune", added: today)
        try book.startAttempt(on: today)
        XCTAssertThrowsError(try book.addSeasonFinish(season: 1, on: .day(today))) { error in
            XCTAssertEqual(error as? AttemptError, .seasonFinishOnlyForSeries)
        }

        var series = Item(type: .series, title: "Andor", added: today)
        try series.startAttempt(on: today)
        XCTAssertThrowsError(try series.addSeasonFinish(season: 0, on: .day(today))) { error in
            XCTAssertEqual(error as? AttemptError, .invalidSeasonNumber)
        }

        try series.addSeasonFinish(season: 1, on: .day(CalendarDate(year: 2026, month: 11, day: 22)))
        XCTAssertEqual(series.attempts[0].seasons, [
            SeasonFinish(season: 1, end: .day(CalendarDate(year: 2026, month: 11, day: 22))),
        ])
        XCTAssertEqual(series.completions, [
            Completion(date: .day(CalendarDate(year: 2026, month: 11, day: 22)), season: 1, format: nil, origin: .cairn),
        ])
        XCTAssertEqual(series.status, .inProgress)
    }

    func testFinishRejectsUnboundedSeriesAndPodcastsButAllowsBoundedRuns() throws {
        var ongoingSeries = Item(type: .series, title: "Severance", added: today)
        try ongoingSeries.startAttempt(on: today)
        XCTAssertFalse(ongoingSeries.canFinish)
        XCTAssertThrowsError(try ongoingSeries.finish(on: .day(today))) { error in
            XCTAssertEqual(error as? AttemptError, .cannotFinishUnboundedRun)
        }
        XCTAssertEqual(ongoingSeries.status, .inProgress)

        var ongoingPodcast = Item(type: .podcast, title: "In Our Time", boundedRun: false, added: today)
        try ongoingPodcast.startAttempt(on: today)
        XCTAssertFalse(ongoingPodcast.canFinish)
        XCTAssertThrowsError(try ongoingPodcast.finish(on: .day(today))) { error in
            XCTAssertEqual(error as? AttemptError, .cannotFinishUnboundedRun)
        }

        var limitedSeries = Item(type: .series, title: "Chernobyl", boundedRun: true, added: today)
        try limitedSeries.startAttempt(on: today)
        try limitedSeries.pause()
        XCTAssertTrue(limitedSeries.canFinish)
        try limitedSeries.finish(on: .day(today))
        XCTAssertEqual(limitedSeries.status, .done)
        XCTAssertEqual(limitedSeries.attempts[0].outcome, .finished)
        XCTAssertEqual(limitedSeries.attempts[0].end, .day(today))
        XCTAssertFalse(limitedSeries.attempts[0].paused)

        var limitedPodcast = Item(type: .podcast, title: "S-Town", boundedRun: true, added: today)
        try limitedPodcast.startAttempt(on: today)
        XCTAssertTrue(limitedPodcast.canFinish)
        try limitedPodcast.finish(on: .day(today))
        XCTAssertEqual(limitedPodcast.status, .done)
    }

    func testDropEndsOpenAttemptKeepingProgressReached() throws {
        var series = Item(type: .series, title: "Lost", added: today)
        try series.startAttempt(on: CalendarDate(year: 2026, month: 11, day: 1))
        try series.logProgress(.seasonEpisode(season: 3, episode: 7))
        try series.pause()
        try series.drop(on: .day(today))

        XCTAssertEqual(series.status, .dropped)
        XCTAssertEqual(series.attempts[0].outcome, .dropped)
        XCTAssertEqual(series.attempts[0].end, .day(today))
        XCTAssertFalse(series.attempts[0].paused)
        XCTAssertEqual(series.attempts[0].progress, .seasonEpisode(season: 3, episode: 7))
        XCTAssertEqual(series.completions, [])
    }

    func testQueueAgainOnDoneOrDroppedItemSetsQueuedAndRejectsOpenAttempt() throws {
        let prior = Attempt(start: .unknown, end: .day(today), outcome: .finished, format: .paper, origin: .cairn)
        var doneBook = Item(type: .book, title: "Dune", added: today, attempts: [prior])
        XCTAssertEqual(doneBook.status, .done)
        XCTAssertTrue(doneBook.canQueueAgain)

        try doneBook.queueAgain()
        XCTAssertTrue(doneBook.queued)
        XCTAssertEqual(doneBook.status, .queued)
        XCTAssertEqual(doneBook.attempts.count, 1)

        var droppedFilm = Item(
            type: .film,
            title: "Heat",
            added: today,
            attempts: [Attempt(start: .day(today), end: .day(today), outcome: .dropped)]
        )
        XCTAssertTrue(droppedFilm.canQueueAgain)
        try droppedFilm.queueAgain()
        XCTAssertEqual(droppedFilm.status, .queued)

        var activeBook = Item(type: .book, title: "Active", added: today)
        try activeBook.startAttempt(on: today, format: .ebook)
        XCTAssertFalse(activeBook.canQueueAgain)
        XCTAssertThrowsError(try activeBook.queueAgain()) { error in
            XCTAssertEqual(error as? AttemptError, .attemptAlreadyOpen)
        }
    }

    func testRecordFinishedAttemptAddsCompletedAttemptWithoutQueuedFlag() throws {
        let finishDate = CalendarDate(year: 2026, month: 11, day: 20)
        var book = Item(type: .book, title: "Dune", added: today, queued: true)
        try book.recordFinishedAttempt(on: .day(finishDate), format: .audiobook)

        XCTAssertFalse(book.queued)
        XCTAssertEqual(book.status, .done)
        XCTAssertEqual(book.attempts, [
            Attempt(
                start: .unknown,
                end: .day(finishDate),
                outcome: .finished,
                format: .audiobook,
                origin: .cairn
            ),
        ])
    }
}
