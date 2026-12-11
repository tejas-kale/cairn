import XCTest
import CairnModel
@testable import CairnMetadata

final class MetadataSearchCoordinatorTests: XCTestCase {
    func testCoordinatorRoutesByTypeFilterAndHydratesStubCandidates() async throws {
        let stub = MatchCandidate(
            type: .film,
            title: "Dune",
            year: 2021,
            ids: ["tmdb": "438631"],
            matchSource: "tmdb",
            needsLookup: true
        )
        let hydrated = MatchCandidate(
            type: .film,
            title: "Dune",
            creator: "Denis Villeneuve",
            year: 2021,
            length: ItemLength(value: 155, unit: .minutes),
            ids: ["tmdb": "438631"],
            link: URL(string: "https://www.themoviedb.org/movie/438631"),
            matchSource: "tmdb",
            needsLookup: false
        )

        let bookSource = StubMetadataSource(
            id: "open_library",
            supportedTypes: [.book],
            searchResults: [
                MatchCandidate(type: .book, title: "Dune", creator: "Frank Herbert", matchSource: "open_library")
            ]
        )
        let filmSource = StubMetadataSource(
            id: "tmdb",
            supportedTypes: [.film, .series],
            searchResults: [stub],
            lookupResult: hydrated
        )

        let coordinator = MetadataSearchCoordinator(sources: [bookSource, filmSource])

        let filmResult = try await coordinator.search(query: "Dune", typeFilter: .film)
        guard case .candidates(let filmCandidates) = filmResult else {
            return XCTFail("Expected .candidates")
        }
        XCTAssertEqual(filmCandidates, [stub])

        let resolved = try await coordinator.hydrateIfNeeded(stub)
        XCTAssertEqual(resolved, hydrated)
    }

    func testApplyingMatchUpdatesMetadataWhilePreservingIdentityAttemptsAndUserFields() {
        let existingID = UUID()
        let added = CalendarDate(year: 2026, month: 11, day: 1)
        let attempt = Attempt(
            start: .day(CalendarDate(year: 2026, month: 11, day: 10)),
            format: .paper,
            progress: .page(45),
            origin: .cairn
        )
        let deadline = Deadline(date: CalendarDate(year: 2026, month: 12, day: 1), note: "book club")
        let rating = Rating(value: 4, scale: 5, origin: .cairn)

        let handEntered = Item(
            id: existingID,
            type: .book,
            title: "dune",
            creator: nil,
            year: nil,
            length: nil,
            ids: [:],
            added: added,
            reasonAdded: "Recommended by friend",
            tags: ["sci-fi"],
            link: nil,
            queued: true,
            deadline: deadline,
            rating: rating,
            attempts: [attempt],
            extraFrontmatter: ["custom_key: keep me"]
        )
        XCTAssertFalse(handEntered.hasMatch)

        let candidate = MatchCandidate(
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            year: 1965,
            length: ItemLength(value: 412, unit: .pages),
            ids: ["open_library": "OL893415W", "isbn13": "9780441013593"],
            link: URL(string: "https://openlibrary.org/works/OL893415W"),
            coverURL: URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"),
            matchSource: "open_library",
            needsLookup: false
        )

        let updated = candidate.applyingMatch(to: handEntered)
        XCTAssertEqual(updated.id, existingID)
        XCTAssertEqual(updated.title, "Dune")
        XCTAssertEqual(updated.creator, "Frank Herbert")
        XCTAssertEqual(updated.year, 1965)
        XCTAssertEqual(updated.length, ItemLength(value: 412, unit: .pages))
        XCTAssertEqual(updated.ids, ["open_library": "OL893415W", "isbn13": "9780441013593"])
        XCTAssertEqual(updated.link, URL(string: "https://openlibrary.org/works/OL893415W"))
        XCTAssertTrue(updated.hasMatch)

        // Preserved fields
        XCTAssertEqual(updated.added, added)
        XCTAssertEqual(updated.reasonAdded, "Recommended by friend")
        XCTAssertEqual(updated.tags, ["sci-fi"])
        XCTAssertTrue(updated.queued)
        XCTAssertEqual(updated.deadline, deadline)
        XCTAssertEqual(updated.rating, rating)
        XCTAssertEqual(updated.attempts, [attempt])
        XCTAssertEqual(updated.extraFrontmatter, ["custom_key: keep me"])
    }

    func testCoordinatorRoutesRealClientsByTypeFilter() async throws {
        let mbJSON = """
        {
          "release-groups": [
            {
              "id": "b1a9c0e7-1234-4abc-9def-0123456789ab",
              "title": "Blue Train",
              "first-release-date": "1957",
              "artist-credit": [{ "name": "John Coltrane" }]
            }
          ]
        }
        """
        let itunesJSON = """
        {
          "resultCount": 1,
          "results": [
            {
              "collectionName": "In Our Time",
              "artistName": "BBC Radio 4",
              "feedUrl": "https://feeds.example.com/inourtime.xml"
            }
          ]
        }
        """
        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>In Our Time</title>
            <itunes:author>BBC Radio 4</itunes:author>
            <itunes:type>episodic</itunes:type>
            <itunes:image href="https://example.com/iot.jpg"/>
            <item><title>Ep 1</title></item>
          </channel>
        </rss>
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            switch url.host {
            case "musicbrainz.org":
                return (Data(mbJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case "itunes.apple.com":
                return (Data(itunesJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case "feeds.example.com":
                return (Data(rssXML.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                XCTFail("Unexpected host requested: \(url)")
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
            }
        }

        let limiter = RateLimiter(minimumIntervalsByHost: [:])
        let coordinator = MetadataSearchCoordinator(sources: [
            OpenLibraryClient(fetcher: mock, rateLimiter: limiter),
            MusicBrainzClient(fetcher: mock, rateLimiter: limiter),
            PodcastClient(fetcher: mock, rateLimiter: limiter),
        ])

        let albumResult = try await coordinator.search(query: "Blue Train", typeFilter: .album)
        guard case .candidates(let albums) = albumResult else {
            return XCTFail("Expected .candidates for album")
        }
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].type, .album)
        XCTAssertEqual(albums[0].creator, "John Coltrane")

        let podcastResult = try await coordinator.search(query: "In Our Time", typeFilter: .podcast)
        guard case .candidates(let podcasts) = podcastResult else {
            return XCTFail("Expected .candidates for podcast")
        }
        XCTAssertEqual(podcasts.count, 1)
        XCTAssertTrue(podcasts[0].needsLookup)

        let hydrated = try await coordinator.hydrateIfNeeded(podcasts[0])
        XCTAssertEqual(hydrated.boundedRun, false)
        XCTAssertEqual(hydrated.coverURL, URL(string: "https://example.com/iot.jpg"))
    }
}

private struct StubMetadataSource: MetadataSource {
    let id: String
    var displayName: String { id }
    let supportedTypes: Set<ItemType>
    let searchResults: [MatchCandidate]
    var lookupResult: MatchCandidate? = nil

    func search(query: String) async throws -> [MatchCandidate] {
        searchResults
    }

    func lookup(id: String) async throws -> MatchCandidate? {
        lookupResult
    }
}
