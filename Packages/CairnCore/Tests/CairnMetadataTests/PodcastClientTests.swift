import XCTest
import CairnModel
@testable import CairnMetadata

final class PodcastClientTests: XCTestCase {
    func testITunesSearchDiscoversFeedURLWithoutUsingAppleArtworkAndHydratesFromRSS() async throws {
        let feedURL = "https://feeds.example.com/serial-show.xml"
        let itunesJSON = """
        {
          "resultCount": 1,
          "results": [
            {
              "collectionId": 917918570,
              "collectionName": "iTunes Show Name",
              "artistName": "iTunes Network",
              "feedUrl": "\(feedURL)",
              "artworkUrl600": "https://is1-ssl.mzstatic.com/image/thumb/apple-artwork-600x600.jpg",
              "trackCount": 99
            }
          ]
        }
        """

        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>Serial</title>
            <link>https://serialpodcast.org</link>
            <itunes:author>Sarah Koenig</itunes:author>
            <itunes:type>serial</itunes:type>
            <itunes:image href="https://serialpodcast.org/images/serial-cover.jpg"/>
            <item>
              <title>Episode 1: The Alibi</title>
              <itunes:author>Episode Guest</itunes:author>
              <itunes:image href="https://serialpodcast.org/images/episode-1.jpg"/>
            </item>
            <item>
              <title>Episode 2: The Breakup</title>
            </item>
            <item>
              <title>Episode 3: Leakin Park</title>
            </item>
          </channel>
        </rss>
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            if url.host == "itunes.apple.com" {
                return (Data(itunesJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.absoluteString == feedURL {
                return (Data(rssXML.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }

        let clock = TestPodcastClock()
        let limiter = RateLimiter(
            minimumIntervalsByHost: ["itunes.apple.com": RateLimiter.defaultITunesInterval],
            now: { clock.current },
            sleep: { duration in await clock.recordSleep(duration) }
        )
        let client = PodcastClient(fetcher: mock, rateLimiter: limiter)
        let coordinator = MetadataSearchCoordinator(sources: [client])

        XCTAssertEqual(client.id, "podcast")
        XCTAssertEqual(client.supportedTypes, [.podcast])

        let searchResults = try await client.search(query: "Serial")
        XCTAssertEqual(searchResults.count, 1)

        let req = try XCTUnwrap(mock.recordedRequests.first)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "itunes.apple.com")
        XCTAssertEqual(components.path, "/search")
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["media"], "podcast")
        XCTAssertEqual(queryItems["term"], "Serial")

        let unhydrated = searchResults[0]
        XCTAssertEqual(unhydrated.type, .podcast)
        XCTAssertEqual(unhydrated.ids, ["feed_url": feedURL])
        XCTAssertTrue(unhydrated.needsLookup)
        XCTAssertNil(unhydrated.coverURL, "Apple iTunes artworkUrl600 must NEVER be used")

        // Hydrate via MetadataSearchCoordinator -> fetches RSS feed
        let hydrated = try await coordinator.hydrateIfNeeded(unhydrated)
        XCTAssertFalse(hydrated.needsLookup)
        XCTAssertEqual(hydrated.type, .podcast)
        XCTAssertEqual(hydrated.title, "Serial")
        XCTAssertEqual(hydrated.creator, "Sarah Koenig")
        XCTAssertEqual(hydrated.length, ItemLength(value: 3, unit: .episodes))
        XCTAssertEqual(hydrated.ids, ["feed_url": feedURL])
        XCTAssertEqual(hydrated.link, URL(string: "https://serialpodcast.org"))
        XCTAssertEqual(
            hydrated.coverURL,
            URL(string: "https://serialpodcast.org/images/serial-cover.jpg")
        )
        XCTAssertEqual(hydrated.boundedRun, true)

        // Second iTunes search exercises the 3100ms rate limit
        _ = try await client.search(query: "Serial")
        XCTAssertEqual(clock.sleeps, [.milliseconds(3100)])
    }

    func testRSSBoundedRunVariantsAndFallbackFields() async throws {
        let feedBase = "https://feeds.example.com"

        // 1. Episodic with legacy <author>, <image><url>, CDATA title, and no <link>
        let episodicXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title><![CDATA[Hardcore History & Friends]]></title>
            <author>Dan Carlin</author>
            <itunes:type>EPISODIC</itunes:type>
            <image>
              <url>https://example.com/legacy-cover.png</url>
              <title>Should Not Override Title</title>
            </image>
            <item><title>Show 1</title></item>
          </channel>
        </rss>
        """

        // 2. <itunes:complete>YeS</itunes:complete> overrides episodic -> boundedRun = true
        let completeXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>Finished Limited Show</title>
            <itunes:type>episodic</itunes:type>
            <itunes:complete>YeS</itunes:complete>
            <item><title>Ep 1</title></item>
          </channel>
        </rss>
        """

        // 3. Neither <itunes:type> nor <itunes:complete> -> boundedRun = nil
        let unspecifiedXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0">
          <channel>
            <title>Plain RSS Show</title>
          </channel>
        </rss>
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            switch url.path {
            case "/episodic.xml":
                return (Data(episodicXML.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/complete.xml":
                return (Data(completeXML.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/plain.xml":
                return (Data(unspecifiedXML.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
            }
        }

        let client = PodcastClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )

        let episodicResult = try await client.lookup(id: "\(feedBase)/episodic.xml")
        let episodic = try XCTUnwrap(episodicResult)
        XCTAssertEqual(episodic.title, "Hardcore History & Friends")
        XCTAssertEqual(episodic.creator, "Dan Carlin")
        XCTAssertEqual(episodic.coverURL, URL(string: "https://example.com/legacy-cover.png"))
        XCTAssertEqual(episodic.link, URL(string: "\(feedBase)/episodic.xml"))
        XCTAssertEqual(episodic.length, ItemLength(value: 1, unit: .episodes))
        XCTAssertEqual(episodic.boundedRun, false)

        let completeResult = try await client.lookup(id: "\(feedBase)/complete.xml")
        let complete = try XCTUnwrap(completeResult)
        XCTAssertEqual(complete.boundedRun, true)

        let plainResult = try await client.lookup(id: "\(feedBase)/plain.xml")
        let plain = try XCTUnwrap(plainResult)
        XCTAssertNil(plain.boundedRun)
        XCTAssertNil(plain.length)
    }

    func testApplePodcastsURLResolvesToDirectMatchViaRSSFeed() async throws {
        let feedURL = "https://feeds.example.com/hh.xml"
        let lookupJSON = """
        {
          "resultCount": 1,
          "results": [
            {
              "collectionId": 173001861,
              "collectionName": "Apple Name",
              "artistName": "Apple Artist",
              "feedUrl": "\(feedURL)",
              "artworkUrl600": "https://is1-ssl.mzstatic.com/apple-only.jpg"
            }
          ]
        }
        """
        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>Dan Carlin's Hardcore History</title>
            <link>https://www.dancarlin.com</link>
            <itunes:author>Dan Carlin</itunes:author>
            <itunes:type>episodic</itunes:type>
            <itunes:image href="https://www.dancarlin.com/cover.jpg"/>
            <item><title>Ep 1</title></item>
            <item><title>Ep 2</title></item>
          </channel>
        </rss>
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            if url.host == "itunes.apple.com", url.path == "/lookup" {
                return (Data(lookupJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.absoluteString == feedURL {
                return (Data(rssXML.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }

        let client = PodcastClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        let result = try await client.resolve(query: "https://podcasts.apple.com/us/podcast/hardcore-history/id173001861")
        guard case .directMatch(let candidate) = result else {
            return XCTFail("Expected .directMatch, got \(result)")
        }

        XCTAssertEqual(candidate.title, "Dan Carlin's Hardcore History")
        XCTAssertEqual(candidate.creator, "Dan Carlin")
        XCTAssertEqual(candidate.coverURL, URL(string: "https://www.dancarlin.com/cover.jpg"))
        XCTAssertEqual(candidate.ids, ["feed_url": feedURL])
        XCTAssertEqual(candidate.length, ItemLength(value: 2, unit: .episodes))
        XCTAssertEqual(candidate.boundedRun, false)
    }
}

private final class TestPodcastClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now
    private(set) var sleeps: [Duration] = []

    var current: ContinuousClock.Instant { lock.withLock { instant } }

    func recordSleep(_ duration: Duration) async {
        lock.withLock {
            sleeps.append(duration)
            instant = instant.advanced(by: duration)
        }
    }
}
