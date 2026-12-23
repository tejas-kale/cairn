import XCTest
import CairnModel
@testable import CairnMetadata

final class SummaryAndGenreExtractionTests: XCTestCase {
    /// Serves canned bodies by URL path (or full URL for feeds); anything else is a 404.
    private func fetcher(_ bodies: [String: String]) -> MockHTTPFetcher {
        MockHTTPFetcher { request in
            let url = request.url!
            guard let body = bodies[url.path] ?? bodies[url.absoluteString] else {
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
            }
            return (Data(body.utf8), MockHTTPFetcher.okResponse(url: url))
        }
    }

    private let noWait = RateLimiter(minimumIntervalsByHost: [:])

    // MARK: - TMDB

    func testTMDBFilmAndSeriesCarryOverviewAndGenres() async throws {
        let client = TMDBClient(apiKey: "k", fetcher: fetcher([
            "/3/movie/976893": #"{"id":976893,"title":"Perfect Days","overview":" A cleaner in Tokyo. ","genres":[{"id":18,"name":"Drama"}]}"#,
            "/3/tv/83867": #"{"id":83867,"name":"Andor","overview":"","genres":[{"id":1,"name":"Sci-Fi & Fantasy"},{"id":2,"name":"Drama"}]}"#,
        ]), rateLimiter: noWait)

        let film = try await client.lookupMovie(tmdbID: 976893)
        XCTAssertEqual(film?.summary, "A cleaner in Tokyo.")
        XCTAssertEqual(film?.genres, ["Drama"])

        let series = try await client.lookupSeries(tmdbID: 83867)
        XCTAssertNil(series?.summary)
        XCTAssertEqual(series?.genres, ["Sci-Fi & Fantasy", "Drama"])
    }

    // MARK: - Open Library

    func testOpenLibraryDetailsReadTheWorkInEitherDescriptionShape() async throws {
        let client = OpenLibraryClient(fetcher: fetcher([
            "/works/OL1W.json": #"{"title":"Dune","description":{"type":"/type/text","value":"Desert planet.\r\n\r\n([source][1])\r\n\r\n[1]: https://example.com\r\n----------\r\nAlso contained in: Omnibus"},"subjects":["Fiction, science fiction, general","nyt:mass-market=2021","Dune (Imaginary place)"]}"#,
            "/works/OL2W.json": #"{"title":"Piranesi","description":"A house.","subjects":["Fantasy fiction"]}"#,
            "/books/OL3M.json": #"{"key":"/books/OL3M","works":[{"key":"/works/OL2W"}]}"#,
            "/isbn/9780441013593.json": #"{"key":"/books/OL9M","works":[{"key":"/works/OL1W"}]}"#,
        ]), rateLimiter: noWait)

        let work = try await client.details(type: .book, ids: ["open_library": "OL1W"])
        XCTAssertEqual(work, MetadataDetails(summary: "Desert planet.", genres: ["Science fiction"]))

        let edition = try await client.details(type: .book, ids: ["open_library": "OL3M"])
        XCTAssertEqual(edition, MetadataDetails(summary: "A house.", genres: ["Fantasy fiction"]))

        let isbnOnly = try await client.details(type: .book, ids: ["isbn13": "9780441013593", "goodreads": "1"])
        XCTAssertEqual(isbnOnly?.summary, "Desert planet.")

        let unknown = try await client.details(type: .book, ids: ["goodreads": "1"])
        XCTAssertNil(unknown)
    }

    func testOpenLibraryDetailsFollowAMergedWork() async throws {
        let client = OpenLibraryClient(fetcher: fetcher([
            "/works/OL893415W.json": #"{"key":"/works/OL893415W","type":{"key":"/type/redirect"},"location":"/works/OL893414W"}"#,
            "/works/OL893414W.json": #"{"title":"Dune","description":"Desert planet.","subjects":["Ecology"]}"#,
        ]), rateLimiter: noWait)
        let details = try await client.details(type: .book, ids: ["open_library": "OL893415W"])
        XCTAssertEqual(details, MetadataDetails(summary: "Desert planet.", genres: ["Ecology"]))

        // The same link pasted into the Add Item sheet.
        let pasted = try await client.resolve(query: "https://openlibrary.org/works/OL893415W")
        guard case .directMatch(let book) = pasted else { return XCTFail("Expected a direct match, got \(pasted)") }
        XCTAssertEqual(book.title, "Dune")
        XCTAssertEqual(book.ids["open_library"], "OL893414W")
    }

    func testOpenLibrarySubjectsAreCleanedDeduplicatedAndCappedAtFive() {
        XCTAssertEqual(MetadataText.genres(fromOpenLibrarySubjects: [
            "Accessible book", "Protected DAISY", "New York Times bestseller", "Large type books",
            "Fiction, fantasy, epic", "FICTION / Fantasy / Epic", "award:hugo_award=1966",
            "Dune (Imaginary place), fiction", "Science fiction, American", "American literature, 1900-1999",
            "Translations into Spanish and several other languages", "Mystery", "Adventure", "Ecology", "Politics",
        ]), ["Fantasy", "Science fiction", "Mystery", "Adventure", "Ecology"])
        XCTAssertEqual(MetadataText.genres(fromOpenLibrarySubjects: ["Fiction", "Fiction, general"]), ["Fiction"])
        XCTAssertEqual(MetadataText.genres(fromOpenLibrarySubjects: []), [])
    }

    /// Subjects as Open Library returned them for Dune and Piranesi in December 2026.
    func testRealOpenLibrarySubjects() {
        XCTAssertEqual(MetadataText.genres(fromOpenLibrarySubjects: [
            "Dune (Imaginary place)", "Fiction", "Fiction, science fiction, general", "New York Times reviewed",
            "Science fiction", "Science-fiction", "American literature", "award:nebula_award=novel", "Hugo Award Winner",
            "Long Now Manual for Civilization", "Ecology", "Fantasy fiction", "Witches in fiction",
        ]), ["Science fiction", "Ecology", "Fantasy fiction"])
        XCTAssertEqual(MetadataText.genres(fromOpenLibrarySubjects: [
            "form:novel", "genre:fantasy", "English literature", "Labyrinths", "Fiction", "Dwellings", "Dead",
        ]), ["Fantasy"])
    }

    func testMarkdownEmphasisIsRemovedFromSummaries() {
        XCTAssertEqual(MetadataText.summary("**From the *New York Times* author**, 2 * 3 rooms"), "From the New York Times author, 2 * 3 rooms")
    }

    // MARK: - MusicBrainz

    func testMusicBrainzPrefersGenresOverTagsMostVotedFirst() async throws {
        let mbid = "11111111-1111-4111-8111-111111111111"
        let tagsOnly = "22222222-2222-4222-8222-222222222222"
        let client = MusicBrainzClient(fetcher: fetcher([
            "/ws/2/release-group/\(mbid)": #"{"id":"\#(mbid)","title":"Promises","genres":[{"name":"jazz","count":2},{"name":"ambient","count":7}],"tags":[{"name":"seen live","count":9}]}"#,
            "/ws/2/release-group/\(tagsOnly)": #"{"id":"\#(tagsOnly)","title":"Other","genres":[],"tags":[{"name":"electronic","count":1},{"name":"bad","count":-1}]}"#,
        ]), rateLimiter: noWait)

        let album = try await client.lookup(id: mbid)
        XCTAssertEqual(album?.genres, ["Ambient", "Jazz"])
        XCTAssertNil(album?.summary)
        let other = try await client.lookup(id: tagsOnly)
        XCTAssertEqual(other?.genres, ["Electronic"])
    }

    func testMusicBrainzDetailsFallBackToTheReleaseWhenTheIDIsNotAReleaseGroup() async throws {
        let mbid = "33333333-3333-4333-8333-333333333333"
        let client = MusicBrainzClient(fetcher: fetcher([
            "/ws/2/release/\(mbid)": #"{"id":"\#(mbid)","title":"Solo","genres":[{"name":"folk","count":1}]}"#,
        ]), rateLimiter: noWait)
        let details = try await client.details(type: .album, ids: ["musicbrainz": mbid])
        XCTAssertEqual(details?.genres, ["Folk"])
    }

    // MARK: - Podcasts

    func testPodcastFeedDescriptionAndCategories() async throws {
        let feed = "https://feeds.example.com/show.xml"
        let xml = """
        <rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>
          <title>Show</title>
          <description><![CDATA[<p>Stories &amp; <b>history</b>.</p><p>Weekly.</p>]]></description>
          <itunes:category text="Society &amp; Culture"><itunes:category text="Documentary"/></itunes:category>
          <itunes:category text="History"/>
          <item><title>One</title><description>Episode text</description><itunes:category text="Comedy"/></item>
        </channel></rss>
        """
        let client = PodcastClient(fetcher: fetcher([feed: xml]), rateLimiter: noWait)
        let show = try await client.lookup(id: feed)
        XCTAssertEqual(show?.summary, "Stories & history.\n\nWeekly.")
        XCTAssertEqual(show?.genres, ["Society & Culture", "Documentary", "History"])
    }

    func testPlainRSSCategoriesAreUsedWhenThereAreNoITunesOnes() async throws {
        let feed = "https://feeds.example.com/plain.xml"
        let xml = "<rss><channel><title>Plain</title><category>Technology</category><category>News</category><item><title>1</title><category>Episode tag</category></item></channel></rss>"
        let client = PodcastClient(fetcher: fetcher([feed: xml]), rateLimiter: noWait)
        let show = try await client.lookup(id: feed)
        XCTAssertEqual(show?.genres, ["Technology", "News"])
    }

    func testITunesGenresAreKeptWhenTheFeedHasNone() async throws {
        let feed = "https://feeds.example.com/bare.xml"
        let client = PodcastClient(fetcher: fetcher([
            "/search": #"{"results":[{"collectionName":"Bare","feedUrl":"\#(feed)","genres":["Comedy","Podcasts"]}]}"#,
            feed: "<rss><channel><title>Bare</title></channel></rss>",
        ]), rateLimiter: noWait)
        let found = try await client.search(query: "bare")
        XCTAssertEqual(found.first?.genres, ["Comedy"])

        let ready = try await MetadataSearchCoordinator(sources: [client]).prepareForAdding(try XCTUnwrap(found.first))
        XCTAssertEqual(ready.genres, ["Comedy"])
    }

    // MARK: - Courses

    func testCourseCandidateKeepsThePageDescription() {
        let page = OpenGraphParser.parse(html: #"<meta property="og:title" content="CS50"><meta property="og:description" content="Intro to &quot;computing&quot;.">"#)
        let course = page.makeCourseCandidate(url: URL(string: "https://example.com/cs50")!)
        XCTAssertEqual(course?.makeItem().summary, "Intro to \"computing\".")
    }

    // MARK: - Adding and backfill

    func testAddingABookFillsSummaryAndGenresWithoutChangingItsOtherFields() async throws {
        let client = OpenLibraryClient(fetcher: fetcher([
            "/works/OL2W.json": #"{"title":"Piranesi (work)","description":"A house.","subjects":["Fantasy"]}"#,
        ]), rateLimiter: noWait)
        let candidate = MatchCandidate(
            type: .book, title: "Piranesi", creator: "Susanna Clarke", year: 2020,
            length: ItemLength(value: 272, unit: .pages), ids: ["open_library": "OL2W"], matchSource: "open_library"
        )
        let item = try await MetadataSearchCoordinator(sources: [client]).prepareForAdding(candidate).makeItem()
        XCTAssertEqual(item.title, "Piranesi")
        XCTAssertEqual(item.length, ItemLength(value: 272, unit: .pages))
        XCTAssertEqual(item.summary, "A house.")
        XCTAssertEqual(item.genres, ["Fantasy"])
    }

    func testABookIsStillAddedWhenItsDetailsCannotBeFetched() async throws {
        let offline = MockHTTPFetcher { _ in throw URLError(.notConnectedToInternet) }
        let client = OpenLibraryClient(fetcher: offline, rateLimiter: noWait)
        let candidate = MatchCandidate(type: .book, title: "Dune", ids: ["open_library": "OL1W"], matchSource: "open_library")
        let ready = try await MetadataSearchCoordinator(sources: [client]).prepareForAdding(candidate)
        XCTAssertEqual(ready.title, "Dune")
        XCTAssertNil(ready.summary)
    }

    func testBackfillNeedsOnlyFieldsTheItemsSourceCanGive() {
        func needs(_ item: Item) -> Bool { MetadataBackfill.needsBackfill(item) }
        XCTAssertTrue(needs(Item(type: .film, title: "A", ids: ["tmdb": "1"])))
        XCTAssertTrue(needs(Item(type: .film, title: "A", ids: ["tmdb": "1"], summary: "S")))
        XCTAssertFalse(needs(Item(type: .film, title: "A", ids: ["tmdb": "1"], summary: "S", genres: ["G"])))
        XCTAssertFalse(needs(Item(type: .film, title: "Entered by hand")))
        XCTAssertFalse(needs(Item(type: .album, title: "A", ids: ["musicbrainz": "x"], genres: ["Jazz"])))
        XCTAssertTrue(needs(Item(type: .course, title: "A", link: URL(string: "https://example.com"))))
        XCTAssertFalse(needs(Item(type: .course, title: "A", summary: "S", link: URL(string: "https://example.com"))))
        XCTAssertFalse(needs(Item(type: .book, title: "A", ids: ["goodreads": "1"])))
    }

    func testBackfillFillsOnlyEmptyFields() {
        let item = Item(type: .film, title: "A", ids: ["tmdb": "1"], summary: "Mine")
        let filled = MetadataBackfill.fill(item, with: MetadataDetails(summary: "Theirs", genres: ["Drama"]))
        XCTAssertEqual(filled.summary, "Mine")
        XCTAssertEqual(filled.genres, ["Drama"])
        XCTAssertEqual(filled.title, "A")
    }

    func testRefreshingAMatchKeepsHandEditedSummaryAndGenres() {
        let edited = Item(type: .film, title: "Heat", ids: ["tmdb": "949"], summary: "Mine", genres: ["Favourite"])
        let fresh = MatchCandidate(type: .film, title: "Heat", ids: ["tmdb": "949"], matchSource: "tmdb", summary: "Theirs", genres: ["Crime"])
        XCTAssertEqual(fresh.applyingMatch(to: edited).summary, "Mine")
        XCTAssertEqual(fresh.applyingMatch(to: edited).genres, ["Favourite"])
        let empty = Item(type: .film, title: "Heat")
        XCTAssertEqual(fresh.applyingMatch(to: empty).summary, "Theirs")
        XCTAssertEqual(fresh.applyingMatch(to: empty).genres, ["Crime"])
    }
}
