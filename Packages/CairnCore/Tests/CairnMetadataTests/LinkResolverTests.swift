import XCTest
import CairnModel
@testable import CairnMetadata

final class LinkResolverTests: XCTestCase {
    func testParseHTTPURLAcceptsHTTPAndHTTPSAndRejectsTitlesAndISBNs() {
        XCTAssertEqual(
            LinkResolver.parseHTTPURL(from: "  https://openlibrary.org/works/OL893415W  ")?.absoluteString,
            "https://openlibrary.org/works/OL893415W"
        )
        XCTAssertEqual(
            LinkResolver.parseHTTPURL(from: "http://example.com/course")?.absoluteString,
            "http://example.com/course"
        )
        XCTAssertNil(LinkResolver.parseHTTPURL(from: "Dune"))
        XCTAssertNil(LinkResolver.parseHTTPURL(from: "978-0-441-01359-3"))
        XCTAssertNil(LinkResolver.parseHTTPURL(from: "https://"))
        XCTAssertNil(LinkResolver.parseHTTPURL(from: "https://example.com/has space"))
        XCTAssertNil(LinkResolver.parseHTTPURL(from: "ftp://example.com/file"))
    }

    func testResolvesOpenLibraryIMDbTMDBMusicBrainzAndApplePodcastsToDirectWork() async throws {
        let mbRG = "b1a9c0e7-1234-4abc-9def-0123456789ab"
        let mbRelease = "11111111-2222-4333-8444-555555555555"

        let olWorkJSON = """
        {
          "key": "/works/OL893415W",
          "title": "Dune",
          "first_publish_date": "1965",
          "covers": [8231856],
          "authors": [{"author": {"key": "/authors/OL79034A"}}]
        }
        """
        let olEditionJSON = """
        {
          "key": "/books/OL7353617M",
          "title": "Dune",
          "number_of_pages": 412,
          "isbn_13": ["9780441013593"],
          "covers": [8231856],
          "works": [{"key": "/works/OL893415W"}]
        }
        """
        let olAuthorJSON = #"{"name": "Frank Herbert"}"#

        let tmdbFindJSON = #"{"movie_results": [{"id": 27205}], "tv_results": [], "tv_episode_results": []}"#
        let tmdbMovieJSON = #"{"id": 27205, "title": "Inception", "release_date": "2010-07-15", "runtime": 148, "external_ids": {"imdb_id": "tt1375666"}, "credits": {"crew": [{"name": "Christopher Nolan", "job": "Director"}]}}"#
        let tmdbTVJSON = #"{"id": 1399, "name": "Game of Thrones", "first_air_date": "2011-04-17", "number_of_episodes": 73, "status": "Ended", "in_production": false, "created_by": [{"name": "David Benioff"}], "external_ids": {"imdb_id": "tt0944947"}}"#

        let mbRGJSON = #"{"id": "\#(mbRG)", "title": "Kind of Blue", "first-release-date": "1959", "artist-credit": [{"name": "Miles Davis"}]}"#
        let mbReleaseJSON = #"{"id": "\#(mbRelease)", "title": "Kind of Blue (Remaster)", "date": "2009", "artist-credit": [{"name": "Miles Davis"}], "release-group": {"id": "\#(mbRG)", "title": "Kind of Blue", "first-release-date": "1959"}}"#

        let podcastLookupJSON = #"{"resultCount": 1, "results": [{"collectionName": "In Our Time", "artistName": "BBC", "feedUrl": "https://feeds.example.com/iot.xml"}]}"#
        let podcastRSS = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
          <channel>
            <title>In Our Time</title>
            <link>https://www.bbc.co.uk/programmes/b006qykl</link>
            <itunes:author>BBC Radio 4</itunes:author>
            <itunes:type>episodic</itunes:type>
            <itunes:image href="https://example.com/iot.jpg"/>
            <item><title>Ep 1</title></item>
          </channel>
        </rss>
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            switch (url.host, url.path) {
            case ("openlibrary.org", "/works/OL893415W.json"):
                return (Data(olWorkJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("openlibrary.org", "/books/OL7353617M.json"):
                return (Data(olEditionJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("openlibrary.org", "/authors/OL79034A.json"):
                return (Data(olAuthorJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("api.themoviedb.org", "/3/find/tt1375666"):
                return (Data(tmdbFindJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("api.themoviedb.org", "/3/movie/27205"):
                return (Data(tmdbMovieJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("api.themoviedb.org", "/3/tv/1399"):
                return (Data(tmdbTVJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("musicbrainz.org", "/ws/2/release-group/\(mbRG)"):
                return (Data(mbRGJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("musicbrainz.org", "/ws/2/release/\(mbRelease)"):
                return (Data(mbReleaseJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("itunes.apple.com", "/lookup"):
                return (Data(podcastLookupJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("feeds.example.com", "/iot.xml"):
                return (Data(podcastRSS.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
            }
        }

        let resolver = makeResolver(fetcher: mock)

        // Open Library /works/ and /books/
        if case .directWork(let olWork) = try await resolver.resolve(url: URL(string: "https://openlibrary.org/works/OL893415W/Dune")!) {
            XCTAssertEqual(olWork.title, "Dune")
            XCTAssertEqual(olWork.ids["open_library"], "OL893415W")
        } else {
            XCTFail("Expected .directWork for Open Library work URL")
        }

        if case .directWork(let olBook) = try await resolver.resolve(url: URL(string: "https://openlibrary.org/books/OL7353617M")!) {
            XCTAssertEqual(olBook.title, "Dune")
            XCTAssertEqual(olBook.length, ItemLength(value: 412, unit: .pages))
        } else {
            XCTFail("Expected .directWork for Open Library edition URL")
        }

        // IMDb
        if case .directWork(let imdbMovie) = try await resolver.resolve(url: URL(string: "https://www.imdb.com/title/tt1375666/")!) {
            XCTAssertEqual(imdbMovie.type, .film)
            XCTAssertEqual(imdbMovie.title, "Inception")
            XCTAssertEqual(imdbMovie.ids["tmdb"], "27205")
        } else {
            XCTFail("Expected .directWork for IMDb URL")
        }

        // TMDB /movie/ and /tv/
        if case .directWork(let tmdbMovie) = try await resolver.resolve(url: URL(string: "https://www.themoviedb.org/movie/27205-inception")!) {
            XCTAssertEqual(tmdbMovie.type, .film)
            XCTAssertEqual(tmdbMovie.title, "Inception")
        } else {
            XCTFail("Expected .directWork for TMDB movie URL")
        }

        if case .directWork(let tmdbSeries) = try await resolver.resolve(url: URL(string: "https://www.themoviedb.org/tv/1399-game-of-thrones")!) {
            XCTAssertEqual(tmdbSeries.type, .series)
            XCTAssertEqual(tmdbSeries.title, "Game of Thrones")
        } else {
            XCTFail("Expected .directWork for TMDB tv URL")
        }

        // MusicBrainz /release-group/ and /release/
        if case .directWork(let albumRG) = try await resolver.resolve(url: URL(string: "https://musicbrainz.org/release-group/\(mbRG)")!) {
            XCTAssertEqual(albumRG.type, .album)
            XCTAssertEqual(albumRG.title, "Kind of Blue")
        } else {
            XCTFail("Expected .directWork for MusicBrainz release-group URL")
        }

        if case .directWork(let albumRel) = try await resolver.resolve(url: URL(string: "https://musicbrainz.org/release/\(mbRelease)")!) {
            XCTAssertEqual(albumRel.type, .album)
            XCTAssertEqual(albumRel.ids["musicbrainz"], mbRG)
        } else {
            XCTFail("Expected .directWork for MusicBrainz release URL")
        }

        // Apple Podcasts
        if case .directWork(let pod) = try await resolver.resolve(url: URL(string: "https://podcasts.apple.com/gb/podcast/in-our-time/id73330895?i=1000123")!) {
            XCTAssertEqual(pod.type, .podcast)
            XCTAssertEqual(pod.title, "In Our Time")
            XCTAssertEqual(pod.ids["feed_url"], "https://feeds.example.com/iot.xml")
        } else {
            XCTFail("Expected .directWork for Apple Podcasts URL")
        }
    }

    func testResolvesGoodreadsViaISBNToDirectWorkAndViaSlugToCandidates() async throws {
        let goodreadsHTMLWithISBN = """
        <html>
          <head>
            <meta property="og:title" content="Dune" />
            <meta property="books:isbn" content="9780441013593" />
            <title>Dune by Frank Herbert | Goodreads</title>
          </head>
        </html>
        """
        let olISBNJSON = """
        {
          "numFound": 1,
          "docs": [
            {
              "key": "/works/OL893415W",
              "title": "Dune",
              "author_name": ["Frank Herbert"],
              "first_publish_year": 1965,
              "isbn": ["9780441013593"],
              "cover_i": 8231856
            }
          ]
        }
        """
        let olTitleMultiJSON = """
        {
          "numFound": 2,
          "docs": [
            { "key": "/works/OL1W", "title": "Foundation", "author_name": ["Isaac Asimov"] },
            { "key": "/works/OL2W", "title": "Foundation and Empire", "author_name": ["Isaac Asimov"] }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            if url.host == "www.goodreads.com", url.path == "/book/show/234225-dune" {
                return (Data(goodreadsHTMLWithISBN.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.host == "www.goodreads.com", url.path == "/book/show/29579-foundation" {
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 403))
            }
            if url.host == "openlibrary.org", url.path == "/search.json" {
                let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let items = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
                if items["isbn"] == "9780441013593" {
                    return (Data(olISBNJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                }
                if items["q"] == "foundation" {
                    return (Data(olTitleMultiJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                }
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }

        let resolver = makeResolver(fetcher: mock, includeTMDB: false)

        if case .directWork(let book) = try await resolver.resolve(url: URL(string: "https://www.goodreads.com/book/show/234225-dune")!) {
            XCTAssertEqual(book.type, .book)
            XCTAssertEqual(book.title, "Dune")
            XCTAssertEqual(book.ids["open_library"], "OL893415W")
            XCTAssertEqual(book.ids["isbn13"], "9780441013593")
            XCTAssertEqual(book.ids["goodreads"], "234225")
        } else {
            XCTFail("Expected .directWork for Goodreads URL with ISBN")
        }

        if case .candidates(let list) = try await resolver.resolve(url: URL(string: "https://www.goodreads.com/book/show/29579-foundation")!) {
            XCTAssertEqual(list.count, 2)
            XCTAssertEqual(list.map(\.title), ["Foundation", "Foundation and Empire"])
        } else {
            XCTFail("Expected .candidates for Goodreads URL fallback to slug search")
        }
    }

    func testResolvesLetterboxdUsingOpenGraphYearToDirectWorkAndAmbiguousSlugToCandidates() async throws {
        let letterboxdHTML = """
        <html>
          <head>
            <meta property="og:title" content="Dune (2021)" />
            <title>Dune (2021) directed by Denis Villeneuve • Letterboxd</title>
          </head>
        </html>
        """
        let multiSearchJSON = """
        {
          "results": [
            { "id": 841, "media_type": "movie", "title": "Dune", "release_date": "1984-12-14" },
            { "id": 438631, "media_type": "movie", "title": "Dune", "release_date": "2021-10-22" },
            { "id": 99999, "media_type": "tv", "name": "Dune", "first_air_date": "2000-12-03" }
          ]
        }
        """
        let dune2021JSON = """
        {
          "id": 438631,
          "title": "Dune",
          "release_date": "2021-10-22",
          "runtime": 155,
          "external_ids": { "imdb_id": "tt1160419" },
          "credits": { "crew": [{ "name": "Denis Villeneuve", "job": "Director" }] }
        }
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            if url.host == "letterboxd.com", url.path == "/film/dune-2021/" {
                return (Data(letterboxdHTML.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.host == "letterboxd.com", url.path == "/film/dune/" {
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 403))
            }
            if url.host == "api.themoviedb.org", url.path == "/3/search/multi" {
                return (Data(multiSearchJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.host == "api.themoviedb.org", url.path == "/3/movie/438631" {
                return (Data(dune2021JSON.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }

        let resolver = makeResolver(fetcher: mock)

        if case .directWork(let film) = try await resolver.resolve(url: URL(string: "https://letterboxd.com/film/dune-2021/")!) {
            XCTAssertEqual(film.type, .film)
            XCTAssertEqual(film.title, "Dune")
            XCTAssertEqual(film.year, 2021)
            XCTAssertEqual(film.creator, "Denis Villeneuve")
            XCTAssertEqual(film.ids["tmdb"], "438631")
        } else {
            XCTFail("Expected .directWork for Letterboxd URL with OG title+year")
        }

        if case .candidates(let films) = try await resolver.resolve(url: URL(string: "https://letterboxd.com/film/dune/")!) {
            XCTAssertEqual(films.count, 2)
            XCTAssertTrue(films.allSatisfy { $0.type == .film })
        } else {
            XCTFail("Expected .candidates for ambiguous Letterboxd slug")
        }
    }

    func testResolvesAppleBooksAndAppleMusicViaITunesLookupToDirectWorkAndCandidates() async throws {
        let appleBookMatchJSON = #"{"resultCount": 1, "results": [{"trackName": "Dune", "artistName": "Frank Herbert", "releaseDate": "1965-08-01T00:00:00Z"}]}"#
        let appleBookNoOLJSON = #"{"resultCount": 1, "results": [{"collectionName": "Indie Handbook", "artistName": "Jane Doe", "releaseDate": "2024-03-10T00:00:00Z"}]}"#
        let appleMusicMatchJSON = #"{"resultCount": 1, "results": [{"collectionName": "Blue Train", "artistName": "John Coltrane", "releaseDate": "1957-09-15T00:00:00Z"}]}"#
        let appleMusicMultiJSON = #"{"resultCount": 1, "results": [{"collectionName": "Greatest Hits", "artistName": "Miles Davis", "releaseDate": "1960-01-01T00:00:00Z"}]}"#

        let olDuneJSON = #"{"numFound": 1, "docs": [{"key": "/works/OL893415W", "title": "Dune", "author_name": ["Frank Herbert"], "first_publish_year": 1965}]}"#
        let olEmptyJSON = #"{"numFound": 0, "docs": []}"#

        let mbSingleJSON = #"{"release-groups": [{"id": "b1a9c0e7-1234-4abc-9def-0123456789ab", "title": "Blue Train", "first-release-date": "1957", "artist-credit": [{"name": "John Coltrane"}]}]}"#
        let mbMultiJSON = #"{"release-groups": [{"id": "11111111-1111-4111-8111-111111111111", "title": "Greatest Hits Vol 1", "artist-credit": [{"name": "Miles Davis"}]}, {"id": "22222222-2222-4222-8222-222222222222", "title": "Greatest Hits Vol 2", "artist-credit": [{"name": "Miles Davis"}]}]}"#

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })

            if url.host == "itunes.apple.com", url.path == "/lookup" {
                switch items["id"] {
                case "597942589": return (Data(appleBookMatchJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                case "999888777": return (Data(appleBookNoOLJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                case "1440811131": return (Data(appleMusicMatchJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                case "777666555": return (Data(appleMusicMultiJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                default: break
                }
            }
            if url.host == "openlibrary.org", url.path == "/search.json" {
                let q = items["q"] ?? ""
                if q.contains("Dune") {
                    return (Data(olDuneJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                }
                return (Data(olEmptyJSON.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.host == "musicbrainz.org", url.path == "/ws/2/release-group" {
                let q = items["query"] ?? ""
                if q.contains("Blue Train") {
                    return (Data(mbSingleJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                }
                if q.contains("Greatest Hits") {
                    return (Data(mbMultiJSON.utf8), MockHTTPFetcher.okResponse(url: url))
                }
            }
            return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
        }

        let resolver = makeResolver(fetcher: mock, includeTMDB: false)

        if case .directWork(let book) = try await resolver.resolve(url: URL(string: "https://books.apple.com/us/book/dune/id597942589")!) {
            XCTAssertEqual(book.type, .book)
            XCTAssertEqual(book.title, "Dune")
            XCTAssertEqual(book.ids["open_library"], "OL893415W")
        } else {
            XCTFail("Expected .directWork for Apple Books URL matched in Open Library")
        }

        if case .directWork(let fallbackBook) = try await resolver.resolve(url: URL(string: "https://books.apple.com/us/audiobook/indie-handbook/id999888777")!) {
            XCTAssertEqual(fallbackBook.type, .book)
            XCTAssertEqual(fallbackBook.title, "Indie Handbook")
            XCTAssertEqual(fallbackBook.creator, "Jane Doe")
            XCTAssertEqual(fallbackBook.year, 2024)
            XCTAssertEqual(fallbackBook.ids["apple_books"], "999888777")
            XCTAssertNil(fallbackBook.coverURL)
        } else {
            XCTFail("Expected .directWork fallback candidate for Apple Books URL")
        }

        if case .directWork(let album) = try await resolver.resolve(url: URL(string: "https://music.apple.com/us/album/blue-train/1440811131")!) {
            XCTAssertEqual(album.type, .album)
            XCTAssertEqual(album.title, "Blue Train")
            XCTAssertEqual(album.ids["musicbrainz"], "b1a9c0e7-1234-4abc-9def-0123456789ab")
        } else {
            XCTFail("Expected .directWork for Apple Music album URL")
        }

        if case .candidates(let albums) = try await resolver.resolve(url: URL(string: "https://music.apple.com/us/album/greatest-hits/777666555?i=123")!) {
            XCTAssertEqual(albums.count, 2)
        } else {
            XCTFail("Expected .candidates when MusicBrainz returns multiple release-groups")
        }
    }

    func testSiteListsVideoAndDeepwellOnlySkipStraightToSendToDeepwell() async throws {
        let mock = MockHTTPFetcher { request in
            XCTFail("Known video/deepwellOnly sites must skip straight to .sendToDeepwell without fetching HTML: \(request.url!)")
            return (Data(), MockHTTPFetcher.okResponse(url: request.url!, statusCode: 404))
        }
        let resolver = makeResolver(fetcher: mock, includeTMDB: false)
        let siteLists = SiteLists(
            video: ["youtube.com", "vimeo.com"],
            episode: ["liberopodcast.com"],
            deepwellOnly: ["substack.com", "paulgraham.com"]
        )

        let ytURL = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!
        if case .sendToDeepwell(let url, let title, let imageURL, let siteName) = try await resolver.resolve(url: ytURL, siteLists: siteLists) {
            XCTAssertEqual(url, ytURL)
            XCTAssertNil(title)
            XCTAssertNil(imageURL)
            XCTAssertEqual(siteName, "youtube.com")
        } else {
            XCTFail("Expected .sendToDeepwell for youtube.com")
        }

        let substackURL = URL(string: "https://stratechery.substack.com/p/ai-and-apps")!
        if case .sendToDeepwell(let url, _, _, let siteName) = try await resolver.resolve(url: substackURL, siteLists: siteLists) {
            XCTAssertEqual(url, substackURL)
            XCTAssertEqual(siteName, "stratechery.substack.com")
        } else {
            XCTFail("Expected .sendToDeepwell for subdomain matching deepwellOnly")
        }

        XCTAssertTrue(mock.recordedRequests.isEmpty)
    }

    func testUnknownURLFetchesHTMLAndExtractsOpenGraphAndFallbackTitle() async throws {
        let courseHTML = """
        <html>
          <head>
            <meta property="og:title" content="Deep Learning Specialization" />
            <meta property="og:image" content="/images/dl-cover.jpg" />
            <meta property="og:description" content="Five-course neural networks series." />
          </head>
        </html>
        """
        let fallbackTitleHTML = """
        <html>
          <head>
            <title>Missing Semester of Your CS Education</title>
          </head>
        </html>
        """

        let mock = MockHTTPFetcher { request in
            let url = try XCTUnwrap(request.url)
            switch (url.host, url.path) {
            case ("example.edu", "/dl"):
                return (Data(courseHTML.utf8), MockHTTPFetcher.okResponse(url: url))
            case ("missing.csail.mit.edu", "/"):
                return (Data(fallbackTitleHTML.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 403))
            }
        }
        let resolver = makeResolver(fetcher: mock, includeTMDB: false)

        let dlURL = URL(string: "https://example.edu/dl")!
        if case .unknownLink(let url, let title, let imageURL, let description) = try await resolver.resolve(url: dlURL) {
            XCTAssertEqual(url, dlURL)
            XCTAssertEqual(title, "Deep Learning Specialization")
            XCTAssertEqual(imageURL, URL(string: "https://example.edu/images/dl-cover.jpg"))
            XCTAssertEqual(description, "Five-course neural networks series.")
        } else {
            XCTFail("Expected .unknownLink with OG tags")
        }

        let mitURL = URL(string: "https://missing.csail.mit.edu/")!
        if case .unknownLink(let url, let title, let imageURL, let description) = try await resolver.resolve(url: mitURL) {
            XCTAssertEqual(url, mitURL)
            XCTAssertEqual(title, "Missing Semester of Your CS Education")
            XCTAssertNil(imageURL)
            XCTAssertNil(description)
        } else {
            XCTFail("Expected .unknownLink with <title> fallback")
        }

        let blockedURL = URL(string: "https://blocked.example.com/course")!
        if case .unknownLink(let url, let title, let imageURL, let description) = try await resolver.resolve(url: blockedURL) {
            XCTAssertEqual(url, blockedURL)
            XCTAssertNil(title)
            XCTAssertNil(imageURL)
            XCTAssertNil(description)
        } else {
            XCTFail("Expected .unknownLink fallback when fetch fails with 403")
        }
    }

    private func makeResolver(fetcher: MockHTTPFetcher, includeTMDB: Bool = true) -> LinkResolver {
        let limiter = RateLimiter(minimumIntervalsByHost: [:])
        return LinkResolver(
            openLibrary: OpenLibraryClient(fetcher: fetcher, rateLimiter: limiter),
            tmdb: includeTMDB ? TMDBClient(
                apiKey: "test-key",
                fetcher: fetcher,
                rateLimiter: limiter,
                today: { CalendarDate(year: 2026, month: 11, day: 24) }
            ) : nil,
            musicBrainz: MusicBrainzClient(fetcher: fetcher, rateLimiter: limiter),
            podcast: PodcastClient(fetcher: fetcher, rateLimiter: limiter),
            fetcher: fetcher,
            rateLimiter: limiter
        )
    }
}
