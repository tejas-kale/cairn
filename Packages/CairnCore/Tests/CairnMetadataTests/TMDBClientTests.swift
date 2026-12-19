import XCTest
import CairnModel
@testable import CairnMetadata

final class TMDBClientTests: XCTestCase {
    func testMultiSearchFiltersMoviesAndSeriesAndSetsPosterURLAndNeedsLookup() async throws {
        let json = """
        {
          "page": 1,
          "results": [
            {
              "id": 27205,
              "media_type": "movie",
              "title": "Inception",
              "original_title": "Inception",
              "release_date": "2010-07-15",
              "poster_path": "/edv5CZvWj09upOsy2Y6IwDhK8bt.jpg"
            },
            {
              "id": 1399,
              "media_type": "tv",
              "name": "Game of Thrones",
              "original_name": "Game of Thrones",
              "first_air_date": "2011-04-17",
              "poster_path": "/1XS1oqL89opfnbLl8WnZY1O1uJx.jpg"
            },
            {
              "id": 525,
              "media_type": "person",
              "name": "Christopher Nolan"
            }
          ]
        }
        """

        let mock = MockHTTPFetcher { request in
            (Data(json.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let client = TMDBClient(
            apiKey: "test-tmdb-key",
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )

        XCTAssertEqual(client.id, "tmdb")
        XCTAssertEqual(client.supportedTypes, [.film, .series])

        let candidates = try await client.search(query: "Inception")

        XCTAssertEqual(mock.recordedRequests.count, 1)
        let req = try XCTUnwrap(mock.recordedRequests.first)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "api.themoviedb.org")
        XCTAssertEqual(components.path, "/3/search/multi")
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["api_key"], "test-tmdb-key")
        XCTAssertEqual(queryItems["query"], "Inception")
        XCTAssertEqual(queryItems["include_adult"], "false")

        XCTAssertEqual(candidates.count, 2)

        let movie = candidates[0]
        XCTAssertEqual(movie.type, .film)
        XCTAssertEqual(movie.title, "Inception")
        XCTAssertEqual(movie.year, 2010)
        XCTAssertEqual(movie.ids, ["tmdb": "27205"])
        XCTAssertEqual(movie.coverURL, URL(string: "https://image.tmdb.org/t/p/w342/edv5CZvWj09upOsy2Y6IwDhK8bt.jpg"))
        XCTAssertEqual(movie.link, URL(string: "https://www.themoviedb.org/movie/27205"))
        XCTAssertEqual(movie.matchSource, "tmdb")
        XCTAssertTrue(movie.needsLookup)

        let series = candidates[1]
        XCTAssertEqual(series.type, .series)
        XCTAssertEqual(series.title, "Game of Thrones")
        XCTAssertEqual(series.year, 2011)
        XCTAssertEqual(series.ids, ["tmdb": "1399"])
        XCTAssertEqual(series.coverURL, URL(string: "https://image.tmdb.org/t/p/w342/1XS1oqL89opfnbLl8WnZY1O1uJx.jpg"))
        XCTAssertEqual(series.link, URL(string: "https://www.themoviedb.org/tv/1399"))
        XCTAssertEqual(series.matchSource, "tmdb")
        XCTAssertTrue(series.needsLookup)
    }

    func testMovieHydrationPopulatesDirectorRuntimeIDsLinkAndRefreshed() async throws {
        let movieJSON = """
        {
          "id": 27205,
          "title": "Inception",
          "release_date": "2010-07-15",
          "runtime": 148,
          "poster_path": "/edv5CZvWj09upOsy2Y6IwDhK8bt.jpg",
          "external_ids": {
            "imdb_id": "tt1375666"
          },
          "credits": {
            "crew": [
              { "name": "Emma Thomas", "job": "Producer" },
              { "name": "Christopher Nolan", "job": "Director" },
              { "name": "Wally Pfister", "job": "Director of Photography" }
            ]
          }
        }
        """

        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)
        let mock = MockHTTPFetcher { request in
            (Data(movieJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let client = TMDBClient(
            apiKey: "test-tmdb-key",
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:]),
            today: { fixedToday }
        )

        let rawCandidate = try await client.lookupMovie(tmdbID: 27205)
        let candidate = try XCTUnwrap(rawCandidate)

        let req = try XCTUnwrap(mock.recordedRequests.first)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/3/movie/27205")
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["append_to_response"], "external_ids,credits")
        XCTAssertEqual(queryItems["api_key"], "test-tmdb-key")

        XCTAssertEqual(candidate.type, .film)
        XCTAssertEqual(candidate.title, "Inception")
        XCTAssertEqual(candidate.creator, "Christopher Nolan")
        XCTAssertEqual(candidate.year, 2010)
        XCTAssertEqual(candidate.length, ItemLength(value: 148, unit: .minutes))
        XCTAssertEqual(candidate.ids, ["tmdb": "27205", "imdb": "tt1375666"])
        XCTAssertEqual(candidate.link, URL(string: "https://www.themoviedb.org/movie/27205"))
        XCTAssertEqual(candidate.coverURL, URL(string: "https://image.tmdb.org/t/p/w342/edv5CZvWj09upOsy2Y6IwDhK8bt.jpg"))
        XCTAssertEqual(candidate.refreshed, fixedToday)
        XCTAssertFalse(candidate.needsLookup)

        let item = candidate.makeItem(added: fixedToday)
        XCTAssertEqual(item.refreshed, fixedToday)

        let viaPrefix = try await client.lookup(id: "movie:27205")
        XCTAssertEqual(viaPrefix, candidate)
    }

    func testSeriesHydrationPopulatesCreatorsEpisodesBoundedRunAndRefreshed() async throws {
        let endedSeriesJSON = """
        {
          "id": 1399,
          "name": "Game of Thrones",
          "first_air_date": "2011-04-17",
          "number_of_episodes": 73,
          "number_of_seasons": 8,
          "seasons": [
            { "season_number": 0, "episode_count": 14 },
            { "season_number": 1, "episode_count": 10 },
            { "season_number": 8, "episode_count": 6 },
            { "season_number": 9, "episode_count": 0 }
          ],
          "in_production": false,
          "status": "Ended",
          "poster_path": "/1XS1oqL89opfnbLl8WnZY1O1uJx.jpg",
          "created_by": [
            { "name": "David Benioff" },
            { "name": "D. B. Weiss" }
          ],
          "external_ids": {
            "imdb_id": "tt0944947"
          }
        }
        """
        let ongoingSeriesJSON = """
        {
          "id": 94997,
          "name": "House of the Dragon",
          "first_air_date": "2022-08-21",
          "number_of_episodes": 18,
          "number_of_seasons": 2,
          "in_production": true,
          "status": "Returning Series",
          "created_by": [
            { "name": "Ryan Condal" }
          ],
          "external_ids": {
            "imdb_id": ""
          }
        }
        """

        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)
        let mock = MockHTTPFetcher { request in
            let path = request.url?.path ?? ""
            let body = path == "/3/tv/1399" ? endedSeriesJSON : ongoingSeriesJSON
            return (Data(body.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let client = TMDBClient(
            apiKey: "test-tmdb-key",
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:]),
            today: { fixedToday }
        )

        let rawEnded = try await client.lookupSeries(tmdbID: 1399)
        let ended = try XCTUnwrap(rawEnded)
        let req = try XCTUnwrap(mock.recordedRequests.first)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/3/tv/1399")
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["append_to_response"], "external_ids")

        XCTAssertEqual(ended.type, .series)
        XCTAssertEqual(ended.title, "Game of Thrones")
        XCTAssertEqual(ended.creator, "David Benioff, D. B. Weiss")
        XCTAssertEqual(ended.year, 2011)
        XCTAssertEqual(ended.length, ItemLength(value: 73, unit: .episodes))
        XCTAssertEqual(ended.boundedRun, true)
        // Specials (season 0) and seasons with no episodes yet are left out.
        XCTAssertEqual(ended.seasonEpisodeCounts, [1: 10, 8: 6])
        XCTAssertEqual(ended.ids, ["tmdb": "1399", "imdb": "tt0944947"])
        XCTAssertEqual(ended.link, URL(string: "https://www.themoviedb.org/tv/1399"))
        XCTAssertEqual(ended.refreshed, fixedToday)
        XCTAssertFalse(ended.needsLookup)

        let rawOngoing = try await client.lookup(id: "tv:94997")
        let ongoing = try XCTUnwrap(rawOngoing)
        XCTAssertEqual(ongoing.boundedRun, false)
        XCTAssertEqual(ongoing.ids, ["tmdb": "94997"]) // empty imdb_id omitted
    }

    func testCoordinatorHydratesSameNumericTMDBIDUsingCandidateType() async throws {
        let movieJSON = #"{"id": 100, "title": "Lock, Stock", "release_date": "1998-08-28", "runtime": 107, "credits": {"crew": [{"name": "Guy Ritchie", "job": "Director"}]}}"#
        let tvJSON = #"{"id": 100, "name": "Ironside", "first_air_date": "1967-09-14", "number_of_episodes": 199, "status": "Ended", "in_production": false}"#

        let mock = MockHTTPFetcher { request in
            switch request.url?.path {
            case "/3/movie/100":
                return (Data(movieJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/3/tv/100":
                return (Data(tvJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: request.url!, statusCode: 404))
            }
        }
        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)
        let client = TMDBClient(
            apiKey: "test-tmdb-key",
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:]),
            today: { fixedToday }
        )
        let coordinator = MetadataSearchCoordinator(sources: [client])

        let tvStub = MatchCandidate(type: .series, title: "Ironside", ids: ["tmdb": "100"], matchSource: "tmdb", needsLookup: true)
        let hydratedTV = try await coordinator.hydrateIfNeeded(tvStub)
        XCTAssertEqual(hydratedTV.type, .series)
        XCTAssertEqual(hydratedTV.title, "Ironside")
        XCTAssertEqual(hydratedTV.length, ItemLength(value: 199, unit: .episodes))
        XCTAssertEqual(mock.recordedRequests.last?.url?.path, "/3/tv/100")

        let movieStub = MatchCandidate(type: .film, title: "Lock, Stock", ids: ["tmdb": "100"], matchSource: "tmdb", needsLookup: true)
        let hydratedMovie = try await coordinator.hydrateIfNeeded(movieStub)
        XCTAssertEqual(hydratedMovie.type, .film)
        XCTAssertEqual(hydratedMovie.creator, "Guy Ritchie")
        XCTAssertEqual(mock.recordedRequests.last?.url?.path, "/3/movie/100")
    }

    func testFindByIMDbIDHandlesMovieSeriesAndEpisodeToParentSeries() async throws {
        let findMovieJSON = #"{"movie_results": [{"id": 27205, "title": "Inception"}], "tv_results": [], "tv_episode_results": []}"#
        let findTVJSON = #"{"movie_results": [], "tv_results": [{"id": 1399, "name": "Game of Thrones"}], "tv_episode_results": []}"#
        let findEpisodeJSON = #"{"movie_results": [], "tv_results": [], "tv_episode_results": [{"id": 63056, "name": "Winter Is Coming", "season_number": 1, "episode_number": 1, "show_id": 1399}]}"#
        let findEmptyJSON = #"{"movie_results": [], "tv_results": [], "tv_episode_results": []}"#

        let movieDetailJSON = #"{"id": 27205, "title": "Inception", "release_date": "2010-07-15", "runtime": 148, "external_ids": {"imdb_id": "tt1375666"}, "credits": {"crew": [{"name": "Christopher Nolan", "job": "Director"}]}}"#
        let tvDetailJSON = #"{"id": 1399, "name": "Game of Thrones", "first_air_date": "2011-04-17", "number_of_episodes": 73, "status": "Ended", "in_production": false, "created_by": [{"name": "David Benioff"}], "external_ids": {"imdb_id": "tt0944947"}}"#

        let mock = MockHTTPFetcher { request in
            switch request.url?.path {
            case "/3/find/tt1375666":
                return (Data(findMovieJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/3/find/tt0944947":
                return (Data(findTVJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/3/find/tt1480055":
                return (Data(findEpisodeJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/3/find/tt0000000":
                return (Data(findEmptyJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/3/movie/27205":
                return (Data(movieDetailJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            case "/3/tv/1399":
                return (Data(tvDetailJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
            default:
                return (Data(), MockHTTPFetcher.okResponse(url: request.url!, statusCode: 404))
            }
        }
        let client = TMDBClient(
            apiKey: "test-tmdb-key",
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:]),
            today: { CalendarDate(year: 2026, month: 11, day: 24) }
        )

        let rawFilm = try await client.findByIMDbID("tt1375666")
        let film = try XCTUnwrap(rawFilm)
        XCTAssertEqual(film.type, .film)
        XCTAssertEqual(film.title, "Inception")
        XCTAssertEqual(film.ids, ["tmdb": "27205", "imdb": "tt1375666"])

        let findReq = try XCTUnwrap(mock.recordedRequests.first)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(findReq.url), resolvingAgainstBaseURL: false))
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryItems["external_source"], "imdb_id")

        let rawSeries = try await client.findByIMDbID("tt0944947")
        let series = try XCTUnwrap(rawSeries)
        XCTAssertEqual(series.type, .series)
        XCTAssertEqual(series.title, "Game of Thrones")
        XCTAssertEqual(series.ids, ["tmdb": "1399", "imdb": "tt0944947"])

        // Episode tconst maps to the parent series, not an episode item
        let rawEpisodeSeries = try await client.findByIMDbID("tt1480055")
        let episodeSeries = try XCTUnwrap(rawEpisodeSeries)
        XCTAssertEqual(episodeSeries.type, .series)
        XCTAssertEqual(episodeSeries.title, "Game of Thrones")
        XCTAssertEqual(episodeSeries.ids, ["tmdb": "1399", "imdb": "tt0944947"])

        let missing = try await client.findByIMDbID("tt0000000")
        XCTAssertNil(missing)

        // Direct link/ID resolution via resolve(query:)
        let resolvedURL = try await client.resolve(query: "https://www.themoviedb.org/movie/27205-inception")
        guard case .directMatch(let directFilm) = resolvedURL else {
            return XCTFail("Expected .directMatch for TMDB URL")
        }
        XCTAssertEqual(directFilm.ids["tmdb"], "27205")

        let resolvedIMDb = try await client.resolve(query: "https://www.imdb.com/title/tt1480055/")
        guard case .directMatch(let directSeries) = resolvedIMDb else {
            return XCTFail("Expected .directMatch for IMDb URL")
        }
        XCTAssertEqual(directSeries.type, .series)
        XCTAssertEqual(directSeries.ids["tmdb"], "1399")
    }

    func testRefreshPolicyFollows170DayThresholdBeforeSixMonths() {
        let asOf = CalendarDate(year: 2026, month: 11, day: 24)
        let exact170DaysAgo = CalendarDate(year: 2026, month: 6, day: 7)
        let day169Ago = CalendarDate(year: 2026, month: 6, day: 8)

        let book = Item(
            type: .book,
            title: "Dune",
            ids: ["open_library": "OL893415W"],
            refreshed: nil,
            added: asOf
        )
        XCTAssertFalse(TMDBRefreshPolicy.needsRefresh(item: book, asOf: asOf))

        let filmMissingRefreshed = Item(
            type: .film,
            title: "Inception",
            ids: ["tmdb": "27205"],
            refreshed: nil,
            added: asOf
        )
        XCTAssertTrue(TMDBRefreshPolicy.needsRefresh(item: filmMissingRefreshed, asOf: asOf))

        let filmFreshAt169Days = Item(
            type: .film,
            title: "Inception",
            ids: ["tmdb": "27205"],
            refreshed: day169Ago,
            added: day169Ago
        )
        XCTAssertFalse(TMDBRefreshPolicy.needsRefresh(item: filmFreshAt169Days, asOf: asOf))

        let filmStaleAt170Days = Item(
            type: .film,
            title: "Inception",
            ids: ["tmdb": "27205"],
            refreshed: exact170DaysAgo,
            added: exact170DaysAgo
        )
        XCTAssertTrue(TMDBRefreshPolicy.needsRefresh(item: filmStaleAt170Days, asOf: asOf))
    }

    func testApplyingTMDBRefreshUpdatesBasicsAndRefreshedWhilePreservingUserState() {
        let fixedID = UUID()
        let oldRefreshed = CalendarDate(year: 2026, month: 1, day: 1)
        let newRefreshed = CalendarDate(year: 2026, month: 11, day: 24)
        let attempt = Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 1)), outcome: .finished, origin: .cairn)
        let rating = Rating(value: 8, scale: 10, origin: .imdb)
        let deadline = Deadline(date: CalendarDate(year: 2026, month: 12, day: 1), note: "rewatch")

        let existing = Item(
            id: fixedID,
            type: .series,
            title: "Old Title",
            creator: "Old Creator",
            year: 2020,
            length: ItemLength(value: 10, unit: .episodes),
            ids: ["tmdb": "1399"],
            boundedRun: false,
            refreshed: oldRefreshed,
            added: oldRefreshed,
            reasonAdded: "Friend pick",
            tags: ["fantasy"],
            link: URL(string: "https://www.themoviedb.org/tv/1399"),
            queued: true,
            deadline: deadline,
            rating: rating,
            attempts: [attempt],
            extraFrontmatter: ["custom: keep"]
        )

        let fresh = MatchCandidate(
            type: .series,
            title: "Game of Thrones",
            creator: "David Benioff, D. B. Weiss",
            year: 2011,
            length: ItemLength(value: 73, unit: .episodes),
            ids: ["tmdb": "1399", "imdb": "tt0944947"],
            link: URL(string: "https://www.themoviedb.org/tv/1399"),
            matchSource: "tmdb",
            needsLookup: false,
            boundedRun: true,
            seasonEpisodeCounts: [1: 10, 2: 10],
            refreshed: newRefreshed
        )

        let updated = fresh.applyingMatch(to: existing)
        XCTAssertEqual(updated.seasonEpisodeCounts, [1: 10, 2: 10])
        XCTAssertEqual(updated.id, fixedID)
        XCTAssertEqual(updated.title, "Game of Thrones")
        XCTAssertEqual(updated.creator, "David Benioff, D. B. Weiss")
        XCTAssertEqual(updated.year, 2011)
        XCTAssertEqual(updated.length, ItemLength(value: 73, unit: .episodes))
        XCTAssertEqual(updated.ids, ["tmdb": "1399", "imdb": "tt0944947"])
        XCTAssertEqual(updated.boundedRun, true)
        XCTAssertEqual(updated.refreshed, newRefreshed)
        XCTAssertEqual(updated.added, oldRefreshed)
        XCTAssertEqual(updated.reasonAdded, "Friend pick")
        XCTAssertEqual(updated.tags, ["fantasy"])
        XCTAssertTrue(updated.queued)
        XCTAssertEqual(updated.deadline, deadline)
        XCTAssertEqual(updated.rating, rating)
        XCTAssertEqual(updated.attempts, [attempt])
        XCTAssertEqual(updated.extraFrontmatter, ["custom: keep"])
    }

    func testEmptyAPIKeySkipsNetworkAndTypeFilterFiltersMultiSearchResults() async throws {
        let emptyClient = TMDBClient(
            apiKey: "   ",
            fetcher: MockHTTPFetcher { _ in
                XCTFail("Empty API key must not make HTTP requests")
                throw MetadataError.invalidResponse
            }
        )
        let emptyResults = try await emptyClient.search(query: "Inception")
        XCTAssertTrue(emptyResults.isEmpty)
        let emptyLookup = try await emptyClient.lookup(id: "movie:27205")
        XCTAssertNil(emptyLookup)
        let emptyFind = try await emptyClient.findByIMDbID("tt1375666")
        XCTAssertNil(emptyFind)

        let multiJSON = """
        {
          "results": [
            {"id": 27205, "media_type": "movie", "title": "Dune", "release_date": "2021-10-22"},
            {"id": 99999, "media_type": "tv", "name": "Dune: Prophecy", "first_air_date": "2024-11-17"}
          ]
        }
        """
        let mock = MockHTTPFetcher { request in
            (Data(multiJSON.utf8), MockHTTPFetcher.okResponse(url: request.url!))
        }
        let client = TMDBClient(
            apiKey: "test-key",
            fetcher: mock,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        let coordinator = MetadataSearchCoordinator(sources: [client])
        let filmOnly = try await coordinator.search(query: "Dune", typeFilter: .film)
        guard case .candidates(let items) = filmOnly else {
            return XCTFail("Expected .candidates")
        }
        XCTAssertEqual(items.map(\.type), [.film])
        XCTAssertEqual(items.map(\.title), ["Dune"])
    }
}
