import XCTest
import CairnModel
@testable import CairnMetadata

final class OpenLibraryClientTests: XCTestCase {
    func testTitleSearchParsesCandidatesAndCoverURLsWithoutEverUsingISBN() async throws {
        let json = """
        {
          "numFound": 3,
          "docs": [
            {
              "key": "/works/OL893415W",
              "title": "Dune",
              "author_name": ["Frank Herbert"],
              "first_publish_year": 1965,
              "number_of_pages_median": 412,
              "isbn": ["0441172717", "9780441013593"],
              "cover_i": 8231856,
              "edition_key": ["OL7353617M"]
            },
            {
              "key": "/works/OL12345W",
              "title": "Dune Messiah",
              "author_name": ["Frank Herbert"],
              "first_publish_year": 1969,
              "isbn": ["9780593098233"],
              "edition_key": ["OL27912345M"]
            },
            {
              "key": "/works/OL99999W",
              "title": "Dune Companion",
              "isbn": ["9780000000002"]
            }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            (Data(json.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let clock = TestRateLimitClock()
        let limiter = RateLimiter(
            minimumIntervalsByHost: ["openlibrary.org": .milliseconds(350)],
            now: { clock.current },
            sleep: { d in await clock.recordSleep(d) }
        )
        let client = OpenLibraryClient(fetcher: mock, rateLimiter: limiter)

        let candidates = try await client.search(query: "Dune")

        // Request assertions
        XCTAssertEqual(mock.recordedRequests.count, 1)
        let req = try XCTUnwrap(mock.recordedRequests.first)
        XCTAssertEqual(req.value(forHTTPHeaderField: "User-Agent"), "Cairn/1.0 (personal macOS app)")
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "openlibrary.org")
        XCTAssertEqual(components.path, "/search.json")
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["q"], "Dune")
        XCTAssertEqual(
            queryItems["fields"],
            "key,title,author_name,first_publish_year,number_of_pages_median,isbn,cover_i,edition_key"
        )

        // Parsed candidate assertions
        XCTAssertEqual(candidates.count, 3)

        let first = candidates[0]
        XCTAssertEqual(first.type, .book)
        XCTAssertEqual(first.title, "Dune")
        XCTAssertEqual(first.creator, "Frank Herbert")
        XCTAssertEqual(first.year, 1965)
        XCTAssertEqual(first.length, ItemLength(value: 412, unit: .pages))
        XCTAssertEqual(first.ids, ["open_library": "OL893415W", "isbn13": "9780441013593"])
        XCTAssertEqual(first.link, URL(string: "https://openlibrary.org/works/OL893415W"))
        XCTAssertEqual(first.coverURL, URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"))
        XCTAssertEqual(first.matchSource, "open_library")
        XCTAssertFalse(first.needsLookup)

        let second = candidates[1]
        XCTAssertEqual(second.ids["open_library"], "OL12345W")
        XCTAssertEqual(second.ids["isbn13"], "9780593098233")
        XCTAssertEqual(second.coverURL, URL(string: "https://covers.openlibrary.org/b/olid/OL27912345M-M.jpg"))

        // Third has neither cover_i nor edition_key: must NOT fall back to /b/isbn/
        let third = candidates[2]
        XCTAssertNil(third.coverURL)

        for candidate in candidates {
            if let cover = candidate.coverURL {
                XCTAssertFalse(cover.path.contains("/b/isbn/"), "Cover URL must never use ISBN: \(cover)")
            }
        }
    }

    func testISBNDetectionHandlesHyphensSpacesISBN10AndRejectsNonISBN() {
        XCTAssertEqual(OpenLibraryClient.detectISBN("978-0-441-01359-3"), "9780441013593")
        XCTAssertEqual(OpenLibraryClient.detectISBN(" 978 0 441 01359 3 "), "9780441013593")
        XCTAssertEqual(OpenLibraryClient.detectISBN("0-441-17271-7"), "0441172717")
        XCTAssertEqual(OpenLibraryClient.detectISBN("080442957x"), "080442957X")
        XCTAssertNil(OpenLibraryClient.detectISBN("1984"))
        XCTAssertNil(OpenLibraryClient.detectISBN("Dune"))
        XCTAssertNil(OpenLibraryClient.detectISBN("9780441013590")) // bad check digit
    }

    func testISBNLookupSingleWorkReturnsDirectMatchWithRateLimitAndUserAgent() async throws {
        let json = """
        {
          "numFound": 1,
          "docs": [
            {
              "key": "/works/OL893415W",
              "title": "Dune",
              "author_name": ["Frank Herbert"],
              "first_publish_year": 1965,
              "number_of_pages_median": 412,
              "isbn": ["0441172717", "9780441013593"],
              "cover_i": 8231856,
              "edition_key": ["OL7353617M"]
            }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            (Data(json.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let clock = TestRateLimitClock()
        let limiter = RateLimiter(
            minimumIntervalsByHost: ["openlibrary.org": .milliseconds(350)],
            now: { clock.current },
            sleep: { d in await clock.recordSleep(d) }
        )
        let client = OpenLibraryClient(fetcher: mock, rateLimiter: limiter)

        let result = try await client.resolve(query: "978-0-441-01359-3")
        guard case .directMatch(let candidate) = result else {
            return XCTFail("Expected .directMatch, got \(result)")
        }

        XCTAssertEqual(candidate.title, "Dune")
        XCTAssertEqual(candidate.creator, "Frank Herbert")
        XCTAssertEqual(candidate.year, 1965)
        XCTAssertEqual(candidate.length, ItemLength(value: 412, unit: .pages))
        XCTAssertEqual(candidate.ids["open_library"], "OL893415W")
        XCTAssertEqual(candidate.ids["isbn13"], "9780441013593")
        XCTAssertEqual(candidate.link, URL(string: "https://openlibrary.org/works/OL893415W"))
        XCTAssertEqual(candidate.coverURL, URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"))
        XCTAssertEqual(candidate.matchSource, "open_library")

        let req = try XCTUnwrap(mock.recordedRequests.first)
        XCTAssertEqual(req.value(forHTTPHeaderField: "User-Agent"), "Cairn/1.0 (personal macOS app)")
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["isbn"], "9780441013593")

        // Second consecutive request exercises 350ms rate limiter spacing
        _ = try await client.resolve(query: "0-441-17271-7")
        XCTAssertEqual(clock.sleeps, [.milliseconds(350)])
    }

    func testISBNFallbackToEditionEndpointWhenSearchIsEmpty() async throws {
        let emptySearchJSON = #"{"numFound": 0, "docs": []}"#
        let editionJSON = """
        {
          "key": "/books/OL7353617M",
          "title": "Dune",
          "publish_date": "1990",
          "number_of_pages": 535,
          "isbn_13": ["9780441013593"],
          "covers": [8231856],
          "works": [{"key": "/works/OL893415W"}]
        }
        """
        let workJSON = """
        {
          "key": "/works/OL893415W",
          "title": "Dune",
          "first_publish_date": "1965",
          "covers": [8231856],
          "authors": [{"author": {"key": "/authors/OL79034A"}}]
        }
        """
        let authorJSON = #"{"name": "Frank Herbert"}"#

        let mock = MockHTTPFetcher { request in
            let path = request.url?.path ?? ""
            let body: String
            switch path {
            case "/search.json": body = emptySearchJSON
            case "/isbn/9780441013593.json": body = editionJSON
            case "/works/OL893415W.json": body = workJSON
            case "/authors/OL79034A.json": body = authorJSON
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: request.url!, statusCode: 404))
            }
            return (Data(body.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }

        let client = OpenLibraryClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        let result = try await client.resolve(query: "9780441013593")
        guard case .directMatch(let candidate) = result else {
            return XCTFail("Expected .directMatch from /isbn fallback, got \(result)")
        }

        XCTAssertEqual(candidate.title, "Dune")
        XCTAssertEqual(candidate.creator, "Frank Herbert")
        XCTAssertEqual(candidate.year, 1965)
        XCTAssertEqual(candidate.length, ItemLength(value: 535, unit: .pages))
        XCTAssertEqual(candidate.ids, ["open_library": "OL893415W", "isbn13": "9780441013593"])
        XCTAssertEqual(candidate.coverURL, URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"))
    }

    func testISBNSameWorkMultipleEditionsDeduplicatesToDirectMatch() async throws {
        let json = """
        {
          "numFound": 2,
          "docs": [
            {
              "key": "/works/OL893415W",
              "title": "Dune",
              "author_name": ["Frank Herbert"],
              "first_publish_year": 1965,
              "cover_i": 8231856
            },
            {
              "key": "/works/OL893415W",
              "title": "Dune (Anniversary Edition)",
              "author_name": ["Frank Herbert"],
              "first_publish_year": 1965
            }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            (Data(json.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let client = OpenLibraryClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        let result = try await client.resolve(query: "9780441013593")
        guard case .directMatch(let candidate) = result else {
            return XCTFail("Expected .directMatch when docs share the same work OLID")
        }
        XCTAssertEqual(candidate.ids["open_library"], "OL893415W")
        XCTAssertEqual(candidate.ids["isbn13"], "9780441013593")
    }

    func testISBNMultipleDistinctWorksReturnsPickListCandidates() async throws {
        let json = """
        {
          "numFound": 2,
          "docs": [
            { "key": "/works/OL1W", "title": "Book One", "author_name": ["Author A"] },
            { "key": "/works/OL2W", "title": "Book Two", "author_name": ["Author B"] }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            (Data(json.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let client = OpenLibraryClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        let result = try await client.resolve(query: "9780441013593")
        guard case .candidates(let items) = result else {
            return XCTFail("Expected .candidates when multiple distinct works match")
        }
        XCTAssertEqual(items.count, 2)
    }

    func testWorkIDLookupFetchesWorkAndAuthor() async throws {
        let workJSON = """
        {
          "key": "/works/OL893415W",
          "title": "Dune",
          "first_publish_date": "1965-08-01",
          "covers": [8231856],
          "authors": [{"author": {"key": "/authors/OL79034A"}}]
        }
        """
        let authorJSON = #"{"name": "Frank Herbert"}"#

        let mock = MockHTTPFetcher { request in
            switch request.url?.path {
            case "/works/OL893415W.json":
                return (Data(workJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/authors/OL79034A.json":
                return (Data(authorJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: request.url!, statusCode: 404))
            }
        }
        let client = OpenLibraryClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        let candidate = try await client.lookup(id: "OL893415W")
        XCTAssertEqual(candidate?.title, "Dune")
        XCTAssertEqual(candidate?.creator, "Frank Herbert")
        XCTAssertEqual(candidate?.year, 1965)
        XCTAssertEqual(candidate?.ids["open_library"], "OL893415W")
        XCTAssertEqual(candidate?.coverURL, URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"))
    }

    func testEditionIDAndBooksURLResolveViaBooksEndpointAndParentWork() async throws {
        let editionJSON = """
        {
          "key": "/books/OL7353617M",
          "title": "Dune",
          "publish_date": "1990",
          "number_of_pages": 535,
          "isbn_13": ["9780441013593"],
          "covers": [8231856],
          "works": [{"key": "/works/OL893415W"}]
        }
        """
        let workJSON = """
        {
          "key": "/works/OL893415W",
          "title": "Dune",
          "first_publish_date": "1965",
          "covers": [8231856],
          "authors": [{"author": {"key": "/authors/OL79034A"}}]
        }
        """
        let authorJSON = #"{"name": "Frank Herbert"}"#

        let mock = MockHTTPFetcher { request in
            switch request.url?.path {
            case "/books/OL7353617M.json":
                return (Data(editionJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/works/OL893415W.json":
                return (Data(workJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/authors/OL79034A.json":
                return (Data(authorJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: request.url!, statusCode: 404))
            }
        }
        let client = OpenLibraryClient(
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )

        let byID = try await client.lookup(id: "OL7353617M")
        XCTAssertEqual(byID?.title, "Dune")
        XCTAssertEqual(byID?.creator, "Frank Herbert")
        XCTAssertEqual(byID?.year, 1965)
        XCTAssertEqual(byID?.length, ItemLength(value: 535, unit: .pages))
        XCTAssertEqual(byID?.ids, ["open_library": "OL893415W", "isbn13": "9780441013593"])

        let resolved = try await client.resolve(query: "https://openlibrary.org/books/OL7353617M/Dune")
        guard case .directMatch(let candidate) = resolved else {
            return XCTFail("Expected .directMatch for /books/OL...M URL")
        }
        XCTAssertEqual(candidate, byID)
    }
}

private final class TestRateLimitClock: @unchecked Sendable {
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
