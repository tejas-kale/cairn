import XCTest
@testable import CairnModel

final class RatingTests: XCTestCase {
    private let today = CalendarDate(year: 2026, month: 11, day: 24)

    func testRatingAnItemReplacesAnyEarlierRatingAndStoresItOnFiveStarsFromCairn() throws {
        var item = Item(
            type: .film,
            title: "Heat",
            added: today,
            rating: Rating(value: 8, scale: 10, origin: .imdb)
        )

        try item.rate(stars: 3)

        XCTAssertEqual(item.rating, Rating(value: 3, scale: 5, origin: .cairn))
        let encoded = FrontmatterCodec.encode(ItemDocument(item: item, body: ""))
        XCTAssertTrue(encoded.contains("rating: {value: 3, scale: 5, origin: cairn}"), encoded)
        XCTAssertEqual(try FrontmatterCodec.decode(encoded).item.rating, Rating(value: 3, scale: 5, origin: .cairn))
    }
}

final class RatingDisplayTests: XCTestCase {
    func testTenPointRatingsShowOnFiveStarsHalvedAndRoundedHalfUp() {
        XCTAssertEqual(Rating(value: 8, scale: 10, origin: .imdb).fiveStarValue, 4)
        XCTAssertEqual(Rating(value: 7, scale: 10, origin: .imdb).fiveStarValue, 4)
        XCTAssertEqual(Rating(value: 5, scale: 10, origin: .imdb).fiveStarValue, 3)
        XCTAssertEqual(Rating(value: 10, scale: 10, origin: .imdb).fiveStarValue, 5)
        XCTAssertEqual(Rating(value: 1, scale: 10, origin: .imdb).fiveStarValue, 1)
    }

    func testFivePointRatingsShowAsTheyAre() {
        XCTAssertEqual(Rating(value: 4, scale: 5, origin: .goodreads).fiveStarValue, 4)
        XCTAssertEqual(Rating(value: 2, scale: 5, origin: .cairn).fiveStarValue, 2)
    }

    func testImportedRatingsDescribeTheirOriginalValueForHover() {
        XCTAssertEqual(Rating(value: 8, scale: 10, origin: .imdb).originalDescription, "8/10 on IMDb")
        XCTAssertEqual(Rating(value: 4, scale: 5, origin: .goodreads).originalDescription, "4/5 on Goodreads")
        XCTAssertNil(Rating(value: 4, scale: 5, origin: .cairn).originalDescription)
    }

    func testImportedTenPointRatingKeepsItsOriginalValueInTheFile() throws {
        let item = Item(
            type: .film,
            title: "Heat",
            added: CalendarDate(year: 2026, month: 11, day: 24),
            rating: Rating(value: 7, scale: 10, origin: .imdb)
        )
        let encoded = FrontmatterCodec.encode(ItemDocument(item: item, body: ""))
        XCTAssertTrue(encoded.contains("rating: {value: 7, scale: 10, origin: imdb}"), encoded)
        XCTAssertEqual(try FrontmatterCodec.decode(encoded).item.rating, Rating(value: 7, scale: 10, origin: .imdb))
    }
}
