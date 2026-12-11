import XCTest
@testable import CairnLookback
import CairnModel

final class LookbackRatingFilterTests: XCTestCase {
    private let today = CalendarDate(year: 2026, month: 11, day: 24)

    private func finishedItem(_ title: String, type: ItemType = .film, rating: Rating?) -> Item {
        Item(
            type: type,
            title: title,
            rating: rating,
            attempts: [Attempt(end: .day(CalendarDate(year: 2026, month: 11, day: 10)), outcome: .finished)]
        )
    }

    func testRatedFilterKeepsOnlyCompletionsRatedAtLeastNStarsOnTheFiveStarScale() {
        let items = [
            finishedItem("Heat", rating: Rating(value: 7, scale: 10, origin: .imdb)),       // shows 4
            finishedItem("Ronin", rating: Rating(value: 6, scale: 10, origin: .imdb)),      // shows 3
            finishedItem("Dune", type: .book, rating: Rating(value: 5, scale: 5, origin: .goodreads)),
            finishedItem("Tenet", rating: Rating(value: 2, scale: 5, origin: .cairn)),
            finishedItem("Unrated", rating: nil),
        ]
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip.md")
        let pieces = [
            Piece(id: "p1", title: "Essay", sourceURL: URL(string: "https://lrb.co.uk/1"), kind: .article, finishedAt: CalendarDate(year: 2026, month: 11, day: 10), origin: .clippings(noteURL)),
        ]

        let filter = LookbackFilter(yearChoice: .year(2026), minimumRating: 4)
        let year = LookbackBuilder.buildYear(2026, from: items, pieces: pieces, filter: filter, today: today)

        XCTAssertEqual(
            Set(year.day(CalendarDate(year: 2026, month: 11, day: 10))?.completions.map(\.itemTitle) ?? []),
            ["Heat", "Dune"]
        )
        // Pieces carry no rating, so a rating filter hides them.
        XCTAssertEqual(year.totalPieceCount, 0)
    }

    func testRatedFilterCountsAsOneActiveFilterAndResetClearsIt() {
        var filter = LookbackFilter(yearChoice: .year(2026))
        XCTAssertNil(filter.minimumRating)

        filter.minimumRating = 3
        XCTAssertEqual(filter.activeFilterCount, 1)
        XCTAssertTrue(filter.hasActiveFilters)

        filter.reset()
        XCTAssertNil(filter.minimumRating)
        XCTAssertEqual(filter.activeFilterCount, 0)
    }

    func testRatedFilterLabelReadsRatedNPlus() {
        XCTAssertEqual(LookbackFilter.ratedLabel(4), "Rated 4+")
    }
}
