import XCTest
import CairnModel
@testable import CairnMetadata

final class MusicBrainzClientTests: XCTestCase {
    func testSearchReleaseGroupsParsesCandidatesHeadersAndCoverArtArchiveURL() async throws {
        let json = """
        {
          "created": "2026-11-24T12:00:00Z",
          "count": 2,
          "offset": 0,
          "release-groups": [
            {
              "id": "b1a9c0e7-1234-4abc-9def-0123456789ab",
              "title": "Kind of Blue",
              "first-release-date": "1959-08-17",
              "artist-credit": [
                {
                  "name": "Miles Davis",
                  "artist": {
                    "id": "561d854a-6a28-4aa7-8c99-323e6ce46c2a",
                    "name": "Miles Davis"
                  }
                }
              ]
            },
            {
              "id": "c2b0d1f8-5678-4def-8abc-fedcba987654",
              "title": "Bitches Brew",
              "first-release-date": "1970",
              "artist-credit": [
                {
                  "name": "Miles Davis",
                  "joinphrase": " & ",
                  "artist": { "name": "Miles Davis" }
                },
                {
                  "name": "Teo Macero",
                  "artist": { "name": "Teo Macero" }
                }
              ]
            }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            (Data(json.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let clock = TestClock()
        let limiter = RateLimiter(
            minimumIntervalsByHost: ["musicbrainz.org": RateLimiter.defaultMusicBrainzInterval],
            now: { clock.current },
            sleep: { duration in await clock.recordSleep(duration) }
        )
        let client = MusicBrainzClient(fetcher: mock, rateLimiter: limiter)

        XCTAssertEqual(client.id, "musicbrainz")
        XCTAssertEqual(client.supportedTypes, [.album])

        let candidates = try await client.search(query: "Kind of Blue")

        XCTAssertEqual(mock.recordedRequests.count, 1)
        let req = try XCTUnwrap(mock.recordedRequests.first)
        XCTAssertEqual(
            req.value(forHTTPHeaderField: "User-Agent"),
            "Cairn/1.0 (https://github.com/tejas-kale/cairn)"
        )
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/json")

        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "musicbrainz.org")
        XCTAssertEqual(components.path, "/ws/2/release-group/")
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["query"], "Kind of Blue")
        XCTAssertEqual(queryItems["fmt"], "json")

        XCTAssertEqual(candidates.count, 2)

        let first = candidates[0]
        XCTAssertEqual(first.type, .album)
        XCTAssertEqual(first.title, "Kind of Blue")
        XCTAssertEqual(first.creator, "Miles Davis")
        XCTAssertEqual(first.year, 1959)
        XCTAssertNil(first.length)
        XCTAssertEqual(first.ids, ["musicbrainz": "b1a9c0e7-1234-4abc-9def-0123456789ab"])
        XCTAssertEqual(
            first.link,
            URL(string: "https://musicbrainz.org/release-group/b1a9c0e7-1234-4abc-9def-0123456789ab")
        )
        XCTAssertEqual(
            first.coverURL,
            URL(string: "https://coverartarchive.org/release-group/b1a9c0e7-1234-4abc-9def-0123456789ab/front-500")
        )
        XCTAssertEqual(first.matchSource, "musicbrainz")
        XCTAssertFalse(first.needsLookup)

        let second = candidates[1]
        XCTAssertEqual(second.creator, "Miles Davis & Teo Macero")
        XCTAssertEqual(second.year, 1970)

        // Second request enforces >= 1 req/s rate limit interval
        _ = try await client.search(query: "Bitches Brew")
        XCTAssertEqual(clock.sleeps, [.milliseconds(1100)])
    }

    func testLookupByMBIDAndResolveReleaseGroupURL() async throws {
        let mbid = "b1a9c0e7-1234-4abc-9def-0123456789ab"
        let json = """
        {
          "id": "\(mbid)",
          "title": "Kind of Blue",
          "first-release-date": "",
          "artist-credit": [
            { "name": "Miles Davis" }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            if url.path == "/ws/2/release-group/\(mbid)" {
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }
        let client = MusicBrainzClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )

        let result = try await client.resolve(query: "https://musicbrainz.org/release-group/\(mbid)")
        guard case .directMatch(let candidate) = result else {
            return XCTFail("Expected .directMatch for MusicBrainz release-group URL, got \(result)")
        }

        XCTAssertEqual(candidate.title, "Kind of Blue")
        XCTAssertEqual(candidate.creator, "Miles Davis")
        XCTAssertNil(candidate.year)
        XCTAssertEqual(candidate.ids, ["musicbrainz": mbid])
        XCTAssertEqual(
            candidate.coverURL,
            URL(string: "https://coverartarchive.org/release-group/\(mbid)/front-500")
        )

        let req = try XCTUnwrap(mock.recordedRequests.first)
        XCTAssertEqual(
            req.value(forHTTPHeaderField: "User-Agent"),
            RateLimiter.musicBrainzUserAgent
        )
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/json")

        let missing = try await client.lookup(id: "00000000-0000-0000-0000-000000000000")
        XCTAssertNil(missing)

        let empty = try await client.search(query: "   ")
        XCTAssertTrue(empty.isEmpty)
    }

    func testLookupAndResolveReleaseURLResolvesViaReleaseGroup() async throws {
        let releaseMBID = "11111111-2222-4333-8444-555555555555"
        let rgMBID = "b1a9c0e7-1234-4abc-9def-0123456789ab"
        let releaseJSON = """
        {
          "id": "\(releaseMBID)",
          "title": "Kind of Blue (Legacy Edition)",
          "date": "2009-01-20",
          "artist-credit": [
            { "name": "Miles Davis" }
          ],
          "release-group": {
            "id": "\(rgMBID)",
            "title": "Kind of Blue",
            "first-release-date": "1959-08-17"
          }
        }
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            if url.path == "/ws/2/release/\(releaseMBID)" {
                return (Data(releaseJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }
        let client = MusicBrainzClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )

        let result = try await client.resolve(query: "https://musicbrainz.org/release/\(releaseMBID)")
        guard case .directMatch(let candidate) = result else {
            return XCTFail("Expected .directMatch for MusicBrainz release URL, got \(result)")
        }

        XCTAssertEqual(candidate.title, "Kind of Blue")
        XCTAssertEqual(candidate.creator, "Miles Davis")
        XCTAssertEqual(candidate.year, 1959)
        XCTAssertEqual(candidate.ids, ["musicbrainz": rgMBID])
        XCTAssertEqual(
            candidate.link,
            URL(string: "https://musicbrainz.org/release-group/\(rgMBID)")
        )
        XCTAssertEqual(
            candidate.coverURL,
            URL(string: "https://coverartarchive.org/release-group/\(rgMBID)/front-500")
        )
    }
}

private final class TestClock: @unchecked Sendable {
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
