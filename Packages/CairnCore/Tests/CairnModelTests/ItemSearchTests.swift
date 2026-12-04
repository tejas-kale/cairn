import XCTest
@testable import CairnModel

final class ItemSearchTests: XCTestCase {
    private let dune = Item(
        type: .book,
        title: "Dune",
        creator: "Frank Herbert",
        year: 1965,
        reasonAdded: "Recommended by Sam",
        tags: ["sci-fi"]
    )

    func testEmptyQueryMatchesEverything() {
        XCTAssertTrue(dune.matches(searchQuery: ""))
        XCTAssertTrue(dune.matches(searchQuery: "   "))
    }

    func testMatchesTitleCaseInsensitively() {
        XCTAssertTrue(dune.matches(searchQuery: "dUNe"))
    }

    func testMatchesCreatorYearTagReasonAndType() {
        XCTAssertTrue(dune.matches(searchQuery: "herbert"))
        XCTAssertTrue(dune.matches(searchQuery: "1965"))
        XCTAssertTrue(dune.matches(searchQuery: "sci-fi"))
        XCTAssertTrue(dune.matches(searchQuery: "sam"))
        XCTAssertTrue(dune.matches(searchQuery: "books"))
    }

    func testEveryWordMustMatchSomeField() {
        XCTAssertTrue(dune.matches(searchQuery: "dune herbert"))
        XCTAssertFalse(dune.matches(searchQuery: "dune asimov"))
    }

    func testIgnoresAccents() {
        let amelie = Item(type: .film, title: "Amélie")
        XCTAssertTrue(amelie.matches(searchQuery: "amelie"))
    }
}
