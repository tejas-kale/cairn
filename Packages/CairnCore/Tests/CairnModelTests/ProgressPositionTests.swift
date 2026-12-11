import XCTest
import CairnModel

final class ProgressPositionTests: XCTestCase {
    private func inProgress(_ type: ItemType, length: ItemLength?, progress: AttemptProgress?) -> Item {
        Item(
            type: type,
            title: "Example",
            length: length,
            attempts: [Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), progress: progress)]
        )
    }

    func testBookPositionIsThePageWithADaysPaceAsPlusOne() throws {
        let item = inProgress(.book, length: ItemLength(value: 796, unit: .pages), progress: .page(312))

        let position = try XCTUnwrap(item.progressPosition(pace: PaceSettings(pagesPerDay: 30)))

        XCTAssertEqual(position.label, "Page")
        XCTAssertEqual(position.value, 312)
        XCTAssertEqual(position.total, 796)
        XCTAssertEqual(position.plusOne, 30)
        XCTAssertEqual(position.quickAmounts, [10, 30])
        XCTAssertEqual(position.progress(at: 342), .page(342))
    }

    func testPositionIsKeptBetweenZeroAndTheLength() throws {
        let item = inProgress(.book, length: ItemLength(value: 796, unit: .pages), progress: .page(780))
        let position = try XCTUnwrap(item.progressPosition(pace: .default))

        XCTAssertEqual(position.progress(at: 810), .page(796))
        XCTAssertEqual(position.progress(at: -3), .page(0))
    }

    func testSeriesPositionIsTheEpisodeInTheCurrentSeason() throws {
        let item = inProgress(.series, length: ItemLength(value: 20, unit: .episodes), progress: .seasonEpisode(season: 2, episode: 4))

        let position = try XCTUnwrap(item.progressPosition(pace: .default))

        XCTAssertEqual(position.label, "Season 2 episode")
        XCTAssertEqual(position.value, 4)
        XCTAssertEqual(position.plusOne, 1)
        XCTAssertEqual(position.quickAmounts, [1])
        XCTAssertEqual(position.progress(at: 5), .seasonEpisode(season: 2, episode: 5))
    }

    func testCourseWithNoProgressStartsAtLessonZero() throws {
        let item = inProgress(.course, length: ItemLength(value: 12, unit: .lessons), progress: nil)

        let position = try XCTUnwrap(item.progressPosition(pace: .default))

        XCTAssertEqual(position.label, "Lesson")
        XCTAssertEqual(position.value, 0)
        XCTAssertEqual(position.total, 12)
        XCTAssertEqual(position.progress(at: 1), .lessons(1))
    }

    func testPodcastCountsEpisodes() throws {
        let item = inProgress(.podcast, length: nil, progress: .episodes(7))

        let position = try XCTUnwrap(item.progressPosition(pace: .default))

        XCTAssertEqual(position.label, "Episode")
        XCTAssertNil(position.total)
        XCTAssertEqual(position.progress(at: 8), .episodes(8))
    }

    func testNoPositionForFilmsOrItemsWithoutAnOpenAttempt() {
        let film = inProgress(.film, length: nil, progress: nil)
        let queued = Item(type: .book, title: "Queued", queued: true)

        XCTAssertNil(film.progressPosition(pace: .default))
        XCTAssertNil(queued.progressPosition(pace: .default))
    }
}
