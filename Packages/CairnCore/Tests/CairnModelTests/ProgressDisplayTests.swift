import XCTest
@testable import CairnModel

final class ProgressDisplayTests: XCTestCase {
    func testNowListUsesTheMacWordingForProgress() {
        XCTAssertEqual(AttemptProgress.page(312).displayString, "Page 312")
        XCTAssertEqual(AttemptProgress.percent(40).displayString, "40%")
        XCTAssertEqual(AttemptProgress.minutes(90).displayString, "90 min")
        XCTAssertEqual(AttemptProgress.seasonEpisode(season: 2, episode: 4).displayString, "S2 E4")
        XCTAssertEqual(AttemptProgress.episodes(1).displayString, "1 episode")
        XCTAssertEqual(AttemptProgress.episodes(3).displayString, "3 episodes")
        XCTAssertEqual(AttemptProgress.lessons(1).displayString, "1 lesson")
        XCTAssertEqual(AttemptProgress.lessons(4).displayString, "4 lessons")
    }

    func testNowListUsesTheMacWordingForFormat() {
        XCTAssertEqual(AttemptFormat.paper.displayName, "Paper")
        XCTAssertEqual(AttemptFormat.ebook.displayName, "Ebook")
        XCTAssertEqual(AttemptFormat.audiobook.displayName, "Audiobook")
        XCTAssertEqual(AttemptFormat(rawValue: "hardcover").displayName, "Hardcover")
    }
}
