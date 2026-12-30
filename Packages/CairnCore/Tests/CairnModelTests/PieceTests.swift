import XCTest
@testable import CairnModel

final class PieceTests: XCTestCase {
    func testPieceSiteNormalizesHostStrippingWWWAndHandlesMissingLink() {
        let noteURL = FileManager.default.temporaryDirectory.appendingPathComponent("clipping.md")
        let withWWW = Piece(
            id: "clipping:1",
            title: "An Article",
            sourceURL: URL(string: "https://WWW.Economist.com/finance/2026/article"),
            kind: .article,
            finishedAt: CalendarDate(year: 2026, month: 11, day: 24),
            origin: .clippings(noteURL)
        )
        XCTAssertEqual(withWWW.site, "economist.com")

        let subdomain = Piece(
            id: "clipping:2",
            title: "A Video",
            sourceURL: URL(string: "https://m.youtube.com/watch?v=123"),
            kind: .video,
            finishedAt: nil,
            origin: .clippings(noteURL)
        )
        XCTAssertEqual(subdomain.site, "m.youtube.com")

        let noLink = Piece(
            id: "clipping:3",
            title: "Offline Note",
            sourceURL: nil,
            kind: .article,
            finishedAt: nil,
            origin: .clippings(noteURL)
        )
        XCTAssertEqual(noLink.site, "(no link)")
    }

    func testSiteNameShowsFamiliarNamesAndKeepsUnrecognisedDomains() {
        func siteName(_ link: String?) -> String {
            Piece(
                id: "clipping:1",
                title: "A Piece",
                sourceURL: link.flatMap(URL.init(string:)),
                kind: .article,
                finishedAt: nil,
                origin: .clippings(URL(fileURLWithPath: "/note.md"))
            ).siteName
        }

        XCTAssertEqual(siteName("https://youtube.com/watch?v=123"), "YouTube")
        XCTAssertEqual(siteName("https://m.youtube.com/watch?v=123"), "YouTube")
        XCTAssertEqual(siteName("https://youtu.be/123"), "YouTube")
        XCTAssertEqual(siteName("https://www.economist.com/finance"), "The Economist")
        XCTAssertEqual(siteName("https://simonwillison.net/2026"), "simonwillison.net")
        XCTAssertEqual(siteName("https://notyoutube.com/1"), "notyoutube.com")
        XCTAssertEqual(siteName(nil), "(no link)")
    }

    func testPieceKindAndOriginCases() {
        XCTAssertEqual(PieceKind.allCases, [.article, .video, .episode])
        XCTAssertEqual(PieceKind.article.displayName, "Article")
        XCTAssertEqual(PieceKind.video.displayName, "Video")
        XCTAssertEqual(PieceKind.episode.displayName, "Episode")

        let clipURL = FileManager.default.temporaryDirectory.appendingPathComponent("note.md")
        let dwURL = FileManager.default.temporaryDirectory.appendingPathComponent("dw-item.md")
        let clipOrigin = PieceOrigin.clippings(clipURL)
        let dwOrigin = PieceOrigin.deepwell(itemID: "dw-123", url: dwURL)

        XCTAssertNotEqual(clipOrigin, dwOrigin)
        XCTAssertEqual(clipOrigin.fileURL, clipURL)
        XCTAssertEqual(dwOrigin.fileURL, dwURL)
    }

    func testDefaultSiteListsMatchSpec() {
        let defaults = SiteLists.default
        XCTAssertTrue(defaults.video.contains("youtube.com"))
        XCTAssertTrue(defaults.video.contains("youtu.be"))
        XCTAssertTrue(defaults.episode.contains("liberopodcast.com"))
        XCTAssertTrue(defaults.episode.contains("pushkin.fm"))
        XCTAssertTrue(defaults.episode.contains("npr.org"))
    }
}
