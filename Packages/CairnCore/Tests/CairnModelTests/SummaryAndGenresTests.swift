import XCTest
@testable import CairnModel

final class SummaryAndGenresTests: XCTestCase {
    private let added = CalendarDate(year: 2026, month: 12, day: 23)

    func testSummaryAndGenresRoundTripAndLeaveTheBodyAlone() throws {
        let item = Item(
            type: .book,
            title: "Piranesi",
            added: added,
            summary: "A house: endless halls, \"statues\" # and tides.\n\nIt's Piranesi's world.",
            genres: ["Children's", "Fantasy, epic", "Mystery"]
        )
        let doc = ItemDocument(item: item, body: "\n# My notes\n\nsummary: not this one\n")

        let decoded = try FrontmatterCodec.decode(FrontmatterCodec.encode(doc))

        XCTAssertEqual(decoded, doc)
        XCTAssertEqual(decoded.item.genres, ["Children's", "Fantasy, epic", "Mystery"])
        XCTAssertEqual(decoded.body, "\n# My notes\n\nsummary: not this one\n")
    }

    func testOlderFileWithoutTheFieldsLoadsAndIsWrittenBackWithoutThem() throws {
        let text = """
        ---
        id: 11111111-2222-4333-8444-555555555555
        type: film
        title: Heat
        added: 2026-11-24
        ---
        Notes.
        """
        let doc = try FrontmatterCodec.decode(text)

        XCTAssertNil(doc.item.summary)
        XCTAssertEqual(doc.item.genres, [])
        XCTAssertEqual(FrontmatterCodec.encode(doc), text)
    }

    func testAHandWrittenSingleGenreLoadsAsOneGenre() throws {
        let text = """
        ---
        id: 11111111-2222-4333-8444-555555555555
        type: film
        title: Heat
        added: 2026-11-24
        genres: Crime
        ---

        """
        XCTAssertEqual(try FrontmatterCodec.decode(text).item.genres, ["Crime"])
    }

    func testSearchMatchesSummaryAndGenres() {
        let item = Item(
            type: .film,
            title: "Perfect Days",
            summary: "A toilet cleaner in Tokyo enjoys a quiet life.",
            genres: ["Drama"]
        )
        XCTAssertTrue(item.matches(searchQuery: "tokyo"))
        XCTAssertTrue(item.matches(searchQuery: "drama quiet"))
        XCTAssertFalse(item.matches(searchQuery: "tokyo comedy"))
    }
}
