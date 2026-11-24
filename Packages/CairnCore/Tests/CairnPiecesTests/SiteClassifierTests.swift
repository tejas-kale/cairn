import XCTest
@testable import CairnPieces
import CairnModel

final class SiteClassifierTests: XCTestCase {
    func testClassifiesVideoHostsIncludingSubdomainsAndShortLinks() {
        let classifier = SiteClassifier(siteLists: .default)

        XCTAssertEqual(classifier.classify(URL(string: "https://www.youtube.com/watch?v=abc")), .video)
        XCTAssertEqual(classifier.classify(URL(string: "https://m.youtube.com/watch?v=abc")), .video)
        XCTAssertEqual(classifier.classify(URL(string: "https://youtu.be/abc")), .video)
        // Must not match unrelated domains ending in the same letters without a dot boundary
        XCTAssertEqual(classifier.classify(URL(string: "https://notyoutube.com/watch?v=abc")), .article)
    }

    func testClassifiesPodcastEpisodeHosts() {
        let classifier = SiteClassifier(siteLists: .default)

        XCTAssertEqual(classifier.classify(URL(string: "https://liberopodcast.com/episodes/42")), .episode)
        XCTAssertEqual(classifier.classify(URL(string: "https://www.pushkin.fm/podcasts/cautionary-tales")), .episode)
        XCTAssertEqual(classifier.classify(URL(string: "https://www.npr.org/2026/11/01/planet-money")), .episode)
        XCTAssertEqual(classifier.classify(URL(string: "https://podcasts.npr.org/episode")), .episode)
    }

    func testClassifiesOtherHostsAndNilAsArticle() {
        let classifier = SiteClassifier(siteLists: .default)

        XCTAssertEqual(classifier.classify(URL(string: "https://www.economist.com/finance")), .article)
        XCTAssertEqual(classifier.classify(URL(string: "https://simonwillison.net/2026/Nov/24/")), .article)
        XCTAssertEqual(classifier.classify(nil), .article)
    }

    func testRespectsCustomSiteListsAndDeepwellOnly() {
        let custom = SiteLists(
            video: ["vimeo.com", "WWW.TWITCH.TV"],
            episode: ["transistor.fm"],
            deepwellOnly: ["medium.com", "substack.com"]
        )
        let classifier = SiteClassifier(siteLists: custom)

        XCTAssertEqual(classifier.classify(URL(string: "https://player.vimeo.com/video/1")), .video)
        XCTAssertEqual(classifier.classify(URL(string: "https://twitch.tv/stream")), .video)
        XCTAssertEqual(classifier.classify(URL(string: "https://youtube.com/watch?v=1")), .article)
        XCTAssertEqual(classifier.classify(URL(string: "https://show.transistor.fm/1")), .episode)

        XCTAssertTrue(classifier.isDeepwellOnly(URL(string: "https://paulkrugman.substack.com/p/post")))
        XCTAssertTrue(classifier.isDeepwellOnly(URL(string: "https://medium.com/@author/story")))
        XCTAssertFalse(classifier.isDeepwellOnly(URL(string: "https://economist.com")))
        XCTAssertFalse(classifier.isDeepwellOnly(nil))
    }
}
