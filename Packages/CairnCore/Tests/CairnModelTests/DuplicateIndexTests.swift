import XCTest
@testable import CairnModel

final class DuplicateIndexTests: XCTestCase {
    private func existing(_ item: Item, matches new: Item) -> Bool {
        DuplicateIndex(items: [item]).existingID(for: new) == item.id
    }

    func testSharedExternalIDIsADuplicateEvenWhenTitleAndYearDiffer() {
        let saved = Item(type: .book, title: "Dune", year: 1965, ids: ["open_library": "OL893415W", "isbn13": "9780441013593"])
        XCTAssertTrue(existing(saved, matches: Item(type: .book, title: "Dune (Movie Tie-In)", year: 2021, ids: ["isbn13": "9780441013593"])))
        XCTAssertFalse(existing(saved, matches: Item(type: .book, title: "Dune Messiah", year: 1969, ids: ["isbn13": "9780593098233"])))
    }

    func testTMDBFilmAndSeriesWithTheSameNumberAreDifferentWorks() {
        let film = Item(type: .film, title: "Lock, Stock", ids: ["tmdb": "100"])
        XCTAssertFalse(existing(film, matches: Item(type: .series, title: "Ironside", ids: ["tmdb": "100"])))
    }

    func testCoursesSharingACoverImageAreNotDuplicates() {
        let ids = ["cover_url": "https://example.com/logo.png"]
        let saved = Item(type: .course, title: "Algebra", ids: ids)
        XCTAssertFalse(existing(saved, matches: Item(type: .course, title: "Geometry", ids: ids)))
    }

    func testSameTypeTitleAndYearIgnoringCaseAccentsAndPunctuation() {
        let saved = Item(type: .film, title: "Amélie & the Painter's Son", year: 2001)
        XCTAssertTrue(existing(saved, matches: Item(type: .film, title: " AMELIE and the painter’s son! ", year: 2001)))
        XCTAssertFalse(existing(saved, matches: Item(type: .film, title: "Amelie and the Painters Son", year: 2002)))
        XCTAssertFalse(existing(saved, matches: Item(type: .film, title: "Amelie and the Painters Son")))
        XCTAssertFalse(existing(saved, matches: Item(type: .book, title: "Amelie and the Painters Son", year: 2001)))
    }

    func testItemsWithoutAYearMatchOnTitle() {
        let saved = Item(type: .podcast, title: "Serial")
        XCTAssertTrue(existing(saved, matches: Item(type: .podcast, title: "serial")))
    }

    func testPunctuationOnlyTitlesStayDistinct() {
        let saved = Item(type: .album, title: "÷", year: 2017)
        XCTAssertFalse(existing(saved, matches: Item(type: .album, title: "=", year: 2017)))
        XCTAssertTrue(existing(saved, matches: Item(type: .album, title: "÷", year: 2017)))
    }

    func testSameTitleItemsFindsWorksWhoseYearDiffers() {
        let saved = Item(type: .film, title: "Dune", year: 2021)
        let index = DuplicateIndex(items: [saved])
        XCTAssertEqual(index.sameTitleID(type: .film, title: "dune"), saved.id)
        XCTAssertNil(index.sameTitleID(type: .book, title: "dune"))
    }

    func testAnIMDbIDIdentifiesAWorkWhateverItsType() {
        let saved = Item(type: .film, title: "Chernobyl", ids: ["imdb": "tt7366338"])
        XCTAssertTrue(existing(saved, matches: Item(type: .series, title: "Chernobyl", year: 2019, ids: ["imdb": "TT7366338"])))
    }

    func testFeedPathsAreCaseSensitiveButHostsAreNot() {
        let saved = Item(type: .podcast, title: "One", ids: ["feed_url": "https://Feeds.example.com/Show.xml"])
        XCTAssertFalse(existing(saved, matches: Item(type: .podcast, title: "Two", ids: ["feed_url": "https://feeds.example.com/show.xml"])))
        XCTAssertTrue(existing(saved, matches: Item(type: .podcast, title: "Two", ids: ["feed_url": "HTTPS://feeds.example.com/Show.xml"])))
    }
}
