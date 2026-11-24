import XCTest
@testable import CairnPieces
import CairnModel

final class PieceMergerTests: XCTestCase {
    func testNormalizeURLTrimsTrailingSlashesAndLowercasesSchemeAndHost() {
        let withSlash = URL(string: "HTTPS://WWW.Example.COM/post/")!
        let withoutSlash = URL(string: "https://www.example.com/post")!
        let multiSlash = URL(string: "https://www.example.com/post///")!

        XCTAssertEqual(PieceMerger.normalizeURL(withSlash), "https://www.example.com/post")
        XCTAssertEqual(PieceMerger.normalizeURL(withoutSlash), "https://www.example.com/post")
        XCTAssertEqual(PieceMerger.normalizeURL(multiSlash), "https://www.example.com/post")

        let rootSlash = URL(string: "https://example.com/")!
        let rootNoSlash = URL(string: "https://example.com")!
        XCTAssertEqual(PieceMerger.normalizeURL(rootSlash), PieceMerger.normalizeURL(rootNoSlash))

        let withQuery = URL(string: "https://YouTube.com/watch/?v=abc123")!
        XCTAssertEqual(PieceMerger.normalizeURL(withQuery), "https://youtube.com/watch?v=abc123")
    }

    func testMergesMatchingURLsTakingEarliestFinishDateAcrossSources() {
        let clipURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip.md")
        let dwURL = FileManager.default.temporaryDirectory.appendingPathComponent("dw.md")

        // Case 1: Clippings finished earlier than Deepwell
        let clipEarlier = Piece(
            id: "clipping:1",
            title: "Shared Essay",
            sourceURL: URL(string: "https://example.com/essay/"),
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 10),
            origin: .clippings(clipURL)
        )
        let dwLater = Piece(
            id: "deepwell:1",
            title: "Shared Essay",
            sourceURL: URL(string: "https://example.com/essay"),
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 20),
            origin: .deepwell(itemID: "1", url: dwURL)
        )

        // Case 2: Deepwell finished earlier than Clippings
        let clipLater = Piece(
            id: "clipping:2",
            title: "Another Video",
            sourceURL: URL(string: "https://youtube.com/watch?v=xyz"),
            kind: .video,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 24),
            origin: .clippings(clipURL)
        )
        let dwEarlier = Piece(
            id: "deepwell:2",
            title: "Another Video",
            sourceURL: URL(string: "https://youtube.com/watch/?v=xyz"),
            kind: .video,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 18),
            origin: .deepwell(itemID: "2", url: dwURL)
        )

        let merged = PieceMerger.merge([clipEarlier, dwLater, clipLater, dwEarlier])
        XCTAssertEqual(merged.count, 2)

        let byTitle = Dictionary(uniqueKeysWithValues: merged.map { ($0.title, $0) })
        let essay = byTitle["Shared Essay"]
        XCTAssertEqual(essay?.finishedAt, CalendarDate(year: 2026, month: 11, day: 10))
        XCTAssertEqual(essay?.origin, .deepwell(itemID: "1", url: dwURL))
        // The merged piece keeps both sources, so the look-back can open the clipping note and open in Deepwell.
        XCTAssertEqual(essay?.origins, [.deepwell(itemID: "1", url: dwURL), .clippings(clipURL)])
        XCTAssertEqual(essay?.sourceNames, "Deepwell, Clippings")
        XCTAssertEqual(clipEarlier.sourceNames, "Clippings")

        let video = byTitle["Another Video"]
        XCTAssertEqual(video?.finishedAt, CalendarDate(year: 2026, month: 11, day: 18))
        XCTAssertEqual(video?.origin, .deepwell(itemID: "2", url: dwURL))
    }

    func testDatedBeatsUndatedAndNoLinkPiecesNeverMerge() {
        let clipURL = FileManager.default.temporaryDirectory.appendingPathComponent("clip.md")
        let dwURL = FileManager.default.temporaryDirectory.appendingPathComponent("dw.md")

        let undatedDW = Piece(
            id: "deepwell:undated",
            title: "Undated Link",
            sourceURL: URL(string: "https://example.com/post/"),
            kind: .article,
            finishedAt: nil,
            origin: .deepwell(itemID: "undated", url: dwURL)
        )
        let datedClip = Piece(
            id: "clipping:dated",
            title: "Undated Link",
            sourceURL: URL(string: "https://example.com/post"),
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 5),
            origin: .clippings(clipURL)
        )

        let noLinkA = Piece(
            id: "clipping:nolink-a",
            title: "Same Title",
            sourceURL: nil,
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 1),
            origin: .clippings(clipURL)
        )
        let noLinkB = Piece(
            id: "deepwell:nolink-b",
            title: "Same Title",
            sourceURL: nil,
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 2),
            origin: .deepwell(itemID: "nolink-b", url: dwURL)
        )

        let merged = PieceMerger.merge([undatedDW, datedClip, noLinkA, noLinkB])
        XCTAssertEqual(merged.count, 3)

        let linked = merged.first { $0.sourceURL != nil }
        XCTAssertEqual(linked?.finishedAt, CalendarDate(year: 2026, month: 11, day: 5))
        XCTAssertEqual(linked?.origin, .deepwell(itemID: "undated", url: dwURL))

        let unlinked = merged.filter { $0.sourceURL == nil }
        XCTAssertEqual(unlinked.count, 2)
    }
}
