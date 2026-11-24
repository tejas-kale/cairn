import XCTest
@testable import CairnImport
import CairnModel
import CairnLibrary

/// IMDb names its exports with a random UUID, so files are recognised by name first and then by header.
final class IMDbFileClassifierTests: XCTestCase {
    private static let listHeader = "Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated"
    private static let ratingsHeader = "Const,Your Rating,Date Rated,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors"

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-imdb-classify-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private var fixtureURL: URL {
        get throws {
            try XCTUnwrap(Bundle.module.url(
                forResource: "3f2c9d1e-7a4b-4c8e-9b21-5d6f0a1e2c3b",
                withExtension: "csv",
                subdirectory: "Fixtures"
            ))
        }
    }

    func testAKnownFileNameDecidesTheKind() {
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: "watchlist.csv", csvText: Self.listHeader), .kind(.watchlist))
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: "check-ins (1).csv", csvText: Self.listHeader), .kind(.checkins))
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: "Ratings.csv", csvText: Self.ratingsHeader), .kind(.ratings))
    }

    func testAnUnknownNameIsRecognisedByItsHeader() {
        let uuidName = "8e9b8aa0-1c2d-4e5f-8a9b-0c1d2e3f4a5b.csv"
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: uuidName, csvText: "\u{FEFF}\(Self.ratingsHeader)\n"), .kind(.ratings))
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: uuidName, csvText: "\(Self.listHeader)\n"), .ambiguous)
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: uuidName, csvText: "Book Id,Title,Author\n1,Dune,Frank Herbert\n"), .notIMDb)
        XCTAssertEqual(IMDbFileClassifier.classify(fileName: "notes.txt", csvText: Self.ratingsHeader), .notIMDb)
    }

    func testAWatchlistWithARandomNameWaitsForTheOwnersChoiceThenImports() async throws {
        let exportDir = try makeTempDir()
        let fixture = try fixtureURL
        try FileManager.default.copyItem(at: fixture, to: exportDir.appendingPathComponent(fixture.lastPathComponent))

        let files = try IMDbExport.readFiles(from: [exportDir])
        XCTAssertEqual(files.map(\.classification), [.ambiguous])
        XCTAssertThrowsError(try IMDbExport(files: files)) { error in
            XCTAssertEqual(error as? IMDbImportError, .noRecognizedCSVFiles)
        }

        let export = try IMDbExport(files: files, choices: [try XCTUnwrap(files.first).url: .watchlist])
        XCTAssertNotNil(export.watchlist)
        XCTAssertNil(export.checkins)

        let root = try makeTempDir()
        let importer = IMDbImporter(libraryStore: LibraryStore(root: root), today: { CalendarDate(year: 2026, month: 11, day: 24) })
        let report = try await importer.importExport(export)
        // Without TMDB every row waits on the review list; the fixture's blank ratings, runtimes and
        // month-only release dates must not stop any row being read.
        XCTAssertEqual(report.skippedCount, 0)
        let list = try ReviewListStore(libraryRoot: root).load(at: try XCTUnwrap(report.reviewListURL))
        XCTAssertEqual(list.pendingRows.map(\.title), ["The Lighthouse Keeper", "Unreleased Thing", "Harbour Lights", "Six Short Winters"])
        XCTAssertEqual(list.pendingRows.map(IMDbImporter.suggestedItemType(for:)), [.film, .film, .series, .series])
    }
}
