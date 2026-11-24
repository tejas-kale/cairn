import XCTest
@testable import CairnImport

final class CSVParserTests: XCTestCase {
    func testParsesHeadersAndRowsWithCaseInsensitiveTrimmedLookup() throws {
        let csv = """
         Book Id , Title , Author
        234225,Dune,Frank Herbert
        101,The Left Hand of Darkness,Ursula K. Le Guin
        """

        let rows = try CSVParser.parse(csv)
        XCTAssertEqual(rows.count, 2)

        XCTAssertEqual(rows[0]["Book Id"], "234225")
        XCTAssertEqual(rows[0]["book id"], "234225")
        XCTAssertEqual(rows[0]["  TITLE "], "Dune")
        XCTAssertEqual(rows[0]["author"], "Frank Herbert")
        XCTAssertEqual(rows[0].fields["Title"], "Dune")

        XCTAssertEqual(rows[1]["title"], "The Left Hand of Darkness")
        XCTAssertEqual(rows[1]["author"], "Ursula K. Le Guin")
        XCTAssertNil(rows[1]["Missing"])
    }

    func testHandlesQuotedCommasEscapedQuotesAndEmbeddedNewlines() throws {
        let csv = "\"Book Id\",\"Title\",\"My Review\"\r\n" +
            "\"1\",\"Dune, Part One\",\"He said \"\"Fear is the mind-killer.\"\"\nLine two.\"\r\n" +
            "\"2\",\"=\"\"9780441013593\"\"\",\"Simple\r\nmultiline\"\r\n"

        let rows = try CSVParser.parse(csv)
        XCTAssertEqual(rows.count, 2)

        XCTAssertEqual(rows[0]["Title"], "Dune, Part One")
        XCTAssertEqual(rows[0]["My Review"], "He said \"Fear is the mind-killer.\"\nLine two.")

        XCTAssertEqual(rows[1]["Title"], "=\"9780441013593\"")
        XCTAssertEqual(rows[1]["My Review"], "Simple\nmultiline")
    }

    func testStripsUTF8BOMAndTrailingNewline() throws {
        let bomCSV = "\u{FEFF}Title,Author\nFoundation,Isaac Asimov\n\n"
        let rows = try CSVParser.parse(bomCSV)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["Title"], "Foundation")
        XCTAssertEqual(rows[0]["Author"], "Isaac Asimov")
    }

    func testEmptyInputReturnsEmptyArray() throws {
        XCTAssertEqual(try CSVParser.parse(""), [])
        XCTAssertEqual(try CSVParser.parse("\u{FEFF}\r\n"), [])
    }

    func testUnterminatedQuoteThrows() {
        let malformed = "Title,Author\n\"Dune,Frank Herbert"
        XCTAssertThrowsError(try CSVParser.parse(malformed)) { error in
            XCTAssertEqual(error as? CSVParserError, .unterminatedQuote)
        }
    }

    func testParsesUTF8Data() throws {
        let data = Data("\u{FEFF}Title,Year\r\nSolaris,1961\r\n".utf8)
        let rows = try CSVParser.parse(data)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["title"], "Solaris")
        XCTAssertEqual(rows[0]["year"], "1961")
    }
}
