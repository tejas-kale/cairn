import XCTest
@testable import CairnModel

final class EpisodeLogTests: XCTestCase {
    private let dec18 = CalendarDate(year: 2026, month: 12, day: 18)
    private let dec19 = CalendarDate(year: 2026, month: 12, day: 19)
    private let dec20 = CalendarDate(year: 2026, month: 12, day: 20)

    func testEpisodeDateShowsYearOnlyOutsideCurrentYear() throws {
        let previous = CalendarDate(year: 2025, month: 12, day: 28)
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        XCTAssertEqual(previous.shortDisplay(relativeTo: dec18),
                       try XCTUnwrap(previous.date()).formatted(style.year()))
        XCTAssertEqual(dec20.shortDisplay(relativeTo: dec18),
                       try XCTUnwrap(dec20.date()).formatted(style))
    }

    private func watching(
        boundedRun: Bool? = nil,
        counts: [Int: Int] = [:],
        progress: AttemptProgress? = nil
    ) -> Item {
        Item(
            type: .series,
            title: "Severance",
            boundedRun: boundedRun,
            seasonEpisodeCounts: counts,
            attempts: [Attempt(start: .day(CalendarDate(year: 2026, month: 12, day: 1)), progress: progress)]
        )
    }

    func testLoggingAnEpisodeAddsADatedEntryAndMovesThePosition() throws {
        var item = watching()
        let loggedAt = Date(timeIntervalSince1970: 1_000)
        try item.logEpisode(season: 1, episode: 3, on: dec18, at: loggedAt)

        XCTAssertEqual(item.openAttempt?.episodes, [EpisodeEntry(season: 1, episode: 3, date: dec18)])
        XCTAssertEqual(item.openAttempt?.progress, .seasonEpisode(season: 1, episode: 3))
        XCTAssertEqual(item.openAttempt?.progressLogged, loggedAt)
        XCTAssertEqual(item.watchedUpTo, EpisodeEntry(season: 1, episode: 3, date: dec18))
    }

    func testLoggingAnEarlierEpisodeKeepsThePosition() throws {
        var item = watching()
        try item.logEpisode(season: 1, episode: 3, on: dec18)
        try item.logEpisode(season: 1, episode: 2, on: dec19)

        XCTAssertEqual(item.openAttempt?.progress, .seasonEpisode(season: 1, episode: 3))
        XCTAssertEqual(item.openAttempt?.episodes.count, 2)
    }

    func testPositionComparesSeasonBeforeEpisode() throws {
        var item = watching(progress: .seasonEpisode(season: 1, episode: 9))
        try item.logEpisode(season: 2, episode: 1, on: dec18)
        XCTAssertEqual(item.openAttempt?.progress, .seasonEpisode(season: 2, episode: 1))

        try item.logEpisode(season: 1, episode: 10, on: dec19)
        XCTAssertEqual(item.openAttempt?.progress, .seasonEpisode(season: 2, episode: 1))
    }

    func testLoggingAfterAGapAddsOnlyThatEpisode() throws {
        var item = watching()
        try item.logEpisode(season: 1, episode: 1, on: dec18)
        try item.logEpisode(season: 1, episode: 4, on: dec19)

        XCTAssertEqual(item.openAttempt?.episodes.map(\.episode), [1, 4])
    }

    func testLoggingTheSameEpisodeAgainAddsASecondEntry() throws {
        var item = watching()
        try item.logEpisode(season: 1, episode: 3, on: dec18)
        try item.logEpisode(season: 1, episode: 3, on: dec19)
        try item.logEpisode(season: 1, episode: 3, on: dec19)

        XCTAssertEqual(item.openAttempt?.episodes, [
            EpisodeEntry(season: 1, episode: 3, date: dec18),
            EpisodeEntry(season: 1, episode: 3, date: dec19),
        ])
        XCTAssertEqual(item.watchedUpTo?.date, dec19)
    }

    func testEntriesAreListedNewestFirst() throws {
        var item = watching()
        try item.logEpisode(season: 1, episode: 2, on: dec19)
        try item.logEpisode(season: 1, episode: 1, on: dec18)
        try item.logEpisode(season: 1, episode: 3, on: dec19)

        XCTAssertEqual(item.currentEpisodeEntries.map(\.episode), [3, 2, 1])
    }

    func testRejectsNonSeriesAndInvalidNumbers() {
        var book = Item(type: .book, title: "Dune", attempts: [Attempt(start: .unknown)])
        XCTAssertThrowsError(try book.logEpisode(season: 1, episode: 1, on: dec18)) {
            XCTAssertEqual($0 as? AttemptError, .unsupportedProgressUnit(.book))
        }
        var series = watching()
        XCTAssertThrowsError(try series.logEpisode(season: 0, episode: 1, on: dec18)) {
            XCTAssertEqual($0 as? AttemptError, .invalidSeasonNumber)
        }
        XCTAssertThrowsError(try series.logEpisode(season: 1, episode: 0, on: dec18)) {
            XCTAssertEqual($0 as? AttemptError, .invalidEpisodeNumber)
        }
    }

    // MARK: - Unstarted series

    func testLoggingOnAQueuedSeriesStartsTheAttemptOnTheEntryDate() throws {
        var item = Item(type: .series, title: "Severance", queued: true)
        let result = try item.logEpisode(season: 1, episode: 1, on: dec18)

        XCTAssertTrue(result.startedAttempt)
        XCTAssertFalse(item.queued)
        XCTAssertEqual(item.status, .inProgress)
        XCTAssertEqual(item.openAttempt?.start, .day(dec18))
        XCTAssertEqual(item.openAttempt?.episodes, [EpisodeEntry(season: 1, episode: 1, date: dec18)])
    }

    func testCannotLogOnAFinishedSeriesWithoutAnAttempt() {
        var item = Item(
            type: .series,
            title: "Severance",
            attempts: [Attempt(start: .unknown, end: .day(dec18), outcome: .finished)]
        )
        XCTAssertFalse(item.canLogEpisode)
        XCTAssertThrowsError(try item.logEpisode(season: 1, episode: 1, on: dec19)) {
            XCTAssertEqual($0 as? AttemptError, .noOpenAttempt)
        }
    }

    // MARK: - Deleting

    func testDeletingAnEntryMovesThePositionToTheHighestRemaining() throws {
        var item = watching()
        try item.logEpisode(season: 1, episode: 2, on: dec18)
        try item.logEpisode(season: 1, episode: 3, on: dec19)
        try item.deleteEpisodeEntry(EpisodeEntry(season: 1, episode: 3, date: dec19))

        XCTAssertEqual(item.openAttempt?.episodes, [EpisodeEntry(season: 1, episode: 2, date: dec18)])
        XCTAssertEqual(item.openAttempt?.progress, .seasonEpisode(season: 1, episode: 2))
    }

    func testDeletingTheLastEntryKeepsThePosition() throws {
        var item = watching()
        try item.logEpisode(season: 1, episode: 3, on: dec18)
        try item.deleteEpisodeEntry(EpisodeEntry(season: 1, episode: 3, date: dec18))

        XCTAssertEqual(item.openAttempt?.episodes, [])
        XCTAssertEqual(item.openAttempt?.progress, .seasonEpisode(season: 1, episode: 3))
    }

    // MARK: - Season and series finish

    func testLoggingTheLastEpisodeOfASeasonRecordsTheSeasonFinish() throws {
        var item = watching(counts: [1: 9, 2: 10])
        let result = try item.logEpisode(season: 1, episode: 9, on: dec18)

        XCTAssertEqual(result.finishedSeason, 1)
        XCTAssertEqual(item.openAttempt?.seasons, [SeasonFinish(season: 1, end: .day(dec18))])
        XCTAssertFalse(result.offersSeriesFinish)
    }

    func testNoSeasonFinishWithoutCountsOrBeforeTheLastEpisode() throws {
        var unknown = watching()
        let r1 = try unknown.logEpisode(season: 1, episode: 9, on: dec18)
        XCTAssertNil(r1.finishedSeason)
        XCTAssertEqual(unknown.openAttempt?.seasons, [])

        var counted = watching(counts: [1: 9])
        let r2 = try counted.logEpisode(season: 1, episode: 8, on: dec18)
        XCTAssertNil(r2.finishedSeason)
        XCTAssertEqual(counted.openAttempt?.seasons, [])
    }

    func testAnExistingSeasonFinishIsNotOverwritten() throws {
        var item = watching(counts: [1: 9])
        try item.addSeasonFinish(season: 1, on: .day(dec18))
        let result = try item.logEpisode(season: 1, episode: 9, on: dec20)

        XCTAssertNil(result.finishedSeason)
        XCTAssertEqual(item.openAttempt?.seasons, [SeasonFinish(season: 1, end: .day(dec18))])
    }

    func testFinalEpisodeOfABoundedRunOffersTheSeriesFinish() throws {
        var item = watching(boundedRun: true, counts: [1: 9, 2: 10])
        let early = try item.logEpisode(season: 1, episode: 9, on: dec18)
        XCTAssertFalse(early.offersSeriesFinish)

        let last = try item.logEpisode(season: 2, episode: 10, on: dec20)
        XCTAssertTrue(last.offersSeriesFinish)
        XCTAssertEqual(last.finishedSeason, 2)
        // Logging never finishes the attempt by itself: the user confirms first.
        XCTAssertEqual(item.status, .inProgress)
    }

    func testOngoingShowsAreNeverOfferedTheSeriesFinish() throws {
        var ongoing = watching(boundedRun: false, counts: [1: 9])
        XCTAssertFalse(try ongoing.logEpisode(season: 1, episode: 9, on: dec18).offersSeriesFinish)

        var unknownRun = watching(boundedRun: nil, counts: [1: 9])
        XCTAssertFalse(try unknownRun.logEpisode(season: 1, episode: 9, on: dec18).offersSeriesFinish)

        var noCounts = watching(boundedRun: true)
        XCTAssertFalse(try noCounts.logEpisode(season: 1, episode: 9, on: dec18).offersSeriesFinish)
    }

    func testEpisodesBeyondAKnownSeasonCountAreRejected() {
        var item = watching(boundedRun: true, counts: [1: 9])
        XCTAssertThrowsError(try item.logEpisode(season: 1, episode: 10, on: dec18)) {
            XCTAssertEqual($0 as? AttemptError, .episodeBeyondSeason(season: 1, count: 9))
        }
        XCTAssertEqual(item.openAttempt?.episodes, [])
        // A season TMDB has no count for yet is accepted.
        XCTAssertNoThrow(try item.logEpisode(season: 2, episode: 1, on: dec18))
    }

    func testDeletingTheFinaleEntryRemovesItsSeasonFinishSoRelogUsesTheNewDate() throws {
        var item = watching(counts: [1: 9, 2: 10])
        try item.logEpisode(season: 1, episode: 9, on: dec18)
        try item.deleteEpisodeEntry(EpisodeEntry(season: 1, episode: 9, date: dec18))
        XCTAssertEqual(item.openAttempt?.seasons, [])

        let result = try item.logEpisode(season: 1, episode: 9, on: dec19)
        XCTAssertEqual(result.finishedSeason, 1)
        XCTAssertEqual(item.openAttempt?.seasons, [SeasonFinish(season: 1, end: .day(dec19))])
    }

    func testDeletingKeepsAHandRecordedSeasonFinishOnAnotherDay() throws {
        var item = watching(counts: [1: 9])
        try item.addSeasonFinish(season: 1, on: .day(dec18))
        try item.logEpisode(season: 1, episode: 9, on: dec20)
        try item.deleteEpisodeEntry(EpisodeEntry(season: 1, episode: 9, date: dec20))

        XCTAssertEqual(item.openAttempt?.seasons, [SeasonFinish(season: 1, end: .day(dec18))])
    }

    func testDeletingRemembersTheEntryAndRelogClearsIt() throws {
        var item = watching()
        let entry = EpisodeEntry(season: 1, episode: 3, date: dec18)
        try item.logEpisode(season: 1, episode: 3, on: dec18)
        try item.deleteEpisodeEntry(entry)
        XCTAssertEqual(item.openAttempt?.deletedEpisodes, [entry])

        try item.logEpisode(season: 1, episode: 3, on: dec18)
        XCTAssertEqual(item.openAttempt?.deletedEpisodes, [])
    }

    // MARK: - Next episode (+1 and the popover)

    func testNextEpisodeStartsAtS1E1AndRollsOverAtAKnownSeasonEnd() throws {
        var item = watching(counts: [1: 9, 2: 10])
        XCTAssertTrue(item.nextEpisode() == (1, 1))

        try item.logEpisode(season: 1, episode: 8, on: dec18)
        XCTAssertTrue(item.nextEpisode() == (1, 9))

        try item.logEpisode(season: 1, episode: 9, on: dec18)
        XCTAssertTrue(item.nextEpisode() == (2, 1))

        try item.logEpisode(season: 2, episode: 10, on: dec18)
        XCTAssertTrue(item.nextEpisode() == (2, 11), "no season 3 known: stay in season 2")
    }

    func testNextEpisodeDoesNotOverflow() {
        let item = watching(progress: .seasonEpisode(season: 1, episode: Int.max))
        XCTAssertTrue(item.nextEpisode() == (1, Int.max))
    }

    func testPlusOneOnASeriesWithNoProgressLogsS1E1() throws {
        let item = watching()
        let position = try XCTUnwrap(item.progressPosition(pace: .default))
        XCTAssertEqual(position.plusOneProgress, .seasonEpisode(season: 1, episode: 1))
    }

    func testPlusOneRollsOverToTheNextSeason() throws {
        let item = watching(counts: [1: 9, 2: 10], progress: .seasonEpisode(season: 1, episode: 9))
        let position = try XCTUnwrap(item.progressPosition(pace: .default))
        XCTAssertEqual(position.plusOneProgress, .seasonEpisode(season: 2, episode: 1))
    }
}
