import XCTest
@testable import CairnModel

final class SiteKindRowsTests: XCTestCase {
    private func pairs(_ rows: [SiteKindRow]) -> [String] {
        rows.map { "\($0.host)=\($0.kind.rawValue)" }
    }

    func testRowsListVideoThenEpisodeThenDeepwellOnly() {
        let lists = SiteLists(video: ["youtube.com"], episode: ["npr.org"], deepwellOnly: ["medium.com"])

        XCTAssertEqual(pairs(lists.rows), ["youtube.com=video", "npr.org=episode", "medium.com=deepwellOnly"])
    }

    func testRowsRoundTripToTheSameLists() {
        let lists = SiteLists(
            video: ["youtube.com", "youtu.be"],
            episode: ["liberopodcast.com", "pushkin.fm"],
            deepwellOnly: ["substack.com"]
        )

        XCTAssertEqual(SiteLists(rows: lists.rows), lists)
    }

    func testChangingARowKindMovesTheHostToThatList() {
        var rows = SiteLists.default.rows
        let index = rows.firstIndex { $0.host == "npr.org" }!
        rows[index].kind = .deepwellOnly

        let lists = SiteLists(rows: rows)

        XCTAssertFalse(lists.episode.contains("npr.org"))
        XCTAssertEqual(lists.deepwellOnly, ["npr.org"])
    }

    func testBlankRowsAreLeftOutUntilAHostIsTyped() {
        let rows = SiteLists.default.rows + [SiteKindRow(host: "   ", kind: .video)]

        XCTAssertEqual(SiteLists(rows: rows), .default)
    }

    func testHostsAreTrimmedAndLowercased() {
        let lists = SiteLists(rows: [SiteKindRow(host: "  Vimeo.COM ", kind: .video)])

        XCTAssertEqual(lists.video, ["vimeo.com"])
    }

    func testAPastedLinkKeepsOnlyItsHost() {
        let lists = SiteLists(rows: [SiteKindRow(host: "https://www.Vimeo.com/channels/staff", kind: .video)])

        XCTAssertEqual(lists.video, ["www.vimeo.com"])
    }

    func testTheFirstRowWinsWhenAHostIsListedTwice() {
        let rows = [
            SiteKindRow(host: "npr.org", kind: .episode),
            SiteKindRow(host: "NPR.org", kind: .video),
        ]

        let lists = SiteLists(rows: rows)

        XCTAssertEqual(lists.episode, ["npr.org"])
        XCTAssertEqual(lists.video, [])
    }

    func testEveryKindHasATitleForThePicker() {
        XCTAssertEqual(SiteKind.allCases.map(\.title), ["Video", "Episode", "Deepwell only"])
    }
}
