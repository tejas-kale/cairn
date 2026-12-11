import XCTest
@testable import CairnImport
import CairnModel
import CairnLibrary
import CairnMetadata
import CairnQueue

final class IMDbImporterTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-imdb-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeImporter(
        root: URL,
        today: CalendarDate = CalendarDate(year: 2026, month: 11, day: 24),
        handler: @escaping MockHTTPFetcher.Handler
    ) -> IMDbImporter {
        let fetcher = MockHTTPFetcher(handler: handler)
        let tmdb = TMDBClient(
            apiKey: "test-tmdb-key",
            fetcher: fetcher,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:]),
            today: { today }
        )
        return IMDbImporter(
            libraryStore: LibraryStore(root: root),
            tmdbClient: tmdb,
            today: { today }
        )
    }

    // MARK: - Slice 1: Watchlist + Ratings (no checkins.csv, no Original Title, Date Rated ignored)

    func testImportsWatchlistOldestFirstAtBottomAndRatingsWithUnknownDateNeverUsingDateRated() async throws {
        let root = try makeTempDir()
        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)

        // Pre-seed one existing queued item to verify watchlist lands at the bottom, oldest Created first
        let store = LibraryStore(root: root)
        let existing = try store.addItem(ItemDocument(
            item: Item(type: .film, title: "Existing Queued", added: fixedToday, queued: true)
        ))

        let importer = makeImporter(root: root, today: fixedToday) { request in
            let url = request.url!
            switch url.path {
            case "/3/find/tt0058003":
                return (Data(#"{"movie_results":[{"id":101}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/movie/101":
                return (Data(#"{"id":101,"title":"Red Desert","release_date":"1964-09-04","runtime":117,"external_ids":{"imdb_id":"tt0058003"},"credits":{"crew":[{"name":"Michelangelo Antonioni","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/find/tt0054389":
                return (Data(#"{"movie_results":[{"id":102}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/movie/102":
                return (Data(#"{"id":102,"title":"Shoot the Piano Player","release_date":"1960-11-25","runtime":92,"external_ids":{"imdb_id":"tt0054389"},"credits":{"crew":[{"name":"François Truffaut","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/find/tt0062622":
                return (Data(#"{"movie_results":[{"id":103}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/movie/103":
                return (Data(#"{"id":103,"title":"2001: A Space Odyssey","release_date":"1968-04-02","runtime":149,"external_ids":{"imdb_id":"tt0062622"},"credits":{"crew":[{"name":"Stanley Kubrick","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            }
        }

        // Older watchlist export lacking Original Title and slight header casing differences
        let watchlistCSV = """
        position,Const,created,Modified,Description,Title,URL,title type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt0062622,2022-05-10,2022-05-10,,"2001: A Space Odyssey",https://www.imdb.com/title/tt0062622/,Movie,8.3,149,1968,"Adventure, Sci-Fi",700000,1968-04-02,"Stanley Kubrick",,
        2,tt0054389,2016-01-15,2016-01-15,,"Shoot the Piano Player",https://www.imdb.com/title/tt0054389/,Movie,7.4,92,1960,"Crime, Drama, Thriller",21077,1962-07-23,"François Truffaut",,
        """

        // Older ratings export lacking Original Title
        let ratingsCSV = """
        Const,your rating,Date Rated,Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors
        tt0058003,8,2018-08-21,"Red Desert",https://www.imdb.com/title/tt0058003,Movie,7.4,117,1964,"Drama",18182,"1965-02-08","Michelangelo Antonioni"
        """

        let report = try await importer.importCSVs(watchlist: watchlistCSV, ratings: ratingsCSV, checkins: nil)
        XCTAssertEqual(report.addedCount, 3)
        XCTAssertEqual(report.updatedCount, 0)
        XCTAssertEqual(report.skippedCount, 0)
        XCTAssertEqual(report.reviewCount, 0)
        XCTAssertNil(report.reviewListURL)

        let snapshot = try store.loadAll()
        XCTAssertEqual(snapshot.items.count, 4)

        // Rated item: 1 finished attempt with .unknown end date (NEVER Date Rated!), Rating(8/10, .imdb)
        let redDesert = try XCTUnwrap(snapshot.items.first { $0.item.ids["imdb"] == "tt0058003" }?.item)
        XCTAssertEqual(redDesert.type, .film)
        XCTAssertEqual(redDesert.status, .done)
        XCTAssertFalse(redDesert.queued)
        XCTAssertEqual(redDesert.rating, Rating(value: 8, scale: 10, origin: .imdb))
        XCTAssertEqual(redDesert.rating?.fiveStarValue, 4)
        XCTAssertEqual(redDesert.attempts, [
            Attempt(start: .unknown, end: .unknown, outcome: .finished, origin: .imdb)
        ])

        // Watchlist items: queued at bottom of Queue.yaml, oldest Created first (2016-01-15 before 2022-05-10)
        let piano = try XCTUnwrap(snapshot.items.first { $0.item.ids["imdb"] == "tt0054389" }?.item)
        let odyssey = try XCTUnwrap(snapshot.items.first { $0.item.ids["imdb"] == "tt0062622" }?.item)
        XCTAssertEqual(piano.status, .queued)
        XCTAssertEqual(piano.added, CalendarDate(year: 2016, month: 1, day: 15))
        XCTAssertTrue(piano.attempts.isEmpty)
        XCTAssertEqual(odyssey.status, .queued)
        XCTAssertEqual(odyssey.added, CalendarDate(year: 2022, month: 5, day: 10))
        XCTAssertTrue(odyssey.attempts.isEmpty)

        XCTAssertEqual(snapshot.queueOrder, [existing.id, piano.id, odyssey.id])
    }

    // MARK: - Slice 2: Check-ins + overlap with ratings & watchlist

    func testCheckinsProduceDayCompletionsAndOverlapWithRatingsWithoutDuplicateUnknownAttempt() async throws {
        let root = try makeTempDir()
        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)
        let store = LibraryStore(root: root)

        let importer = makeImporter(root: root, today: fixedToday) { request in
            let url = request.url!
            switch url.path {
            case "/3/find/tt1375666":
                return (Data(#"{"movie_results":[{"id":27205}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/movie/27205":
                return (Data(#"{"id":27205,"title":"Inception","release_date":"2010-07-15","runtime":148,"external_ids":{"imdb_id":"tt1375666"},"credits":{"crew":[{"name":"Christopher Nolan","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/find/tt0133093":
                return (Data(#"{"movie_results":[{"id":603}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/movie/603":
                return (Data(#"{"id":603,"title":"The Matrix","release_date":"1999-03-31","runtime":136,"external_ids":{"imdb_id":"tt0133093"},"credits":{"crew":[{"name":"Lana Wachowski","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            }
        }

        let watchlistCSV = """
        Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt0133093,2021-02-01,2021-02-01,,"The Matrix","The Matrix",https://www.imdb.com/title/tt0133093/,Movie,8.7,136,1999,"Action, Sci-Fi",2000000,1999-03-31,"Lana Wachowski",,
        """

        // Inception checked in twice (rewatch on a later date, one with timestamp suffix); The Matrix checked in once
        let checkinsCSV = """
        Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt1375666,2020-03-14,2020-03-14,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action, Sci-Fi",2500000,2010-07-16,"Christopher Nolan",9,2020-03-15
        2,tt1375666,2024-08-10T21:15:00Z,2024-08-10,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action, Sci-Fi",2500000,2010-07-16,"Christopher Nolan",9,2020-03-15
        3,tt0133093,2023-11-05,2023-11-05,,"The Matrix","The Matrix",https://www.imdb.com/title/tt0133093/,Movie,8.7,136,1999,"Action, Sci-Fi",2000000,1999-03-31,"Lana Wachowski",,
        """

        let ratingsCSV = """
        Const,Your Rating,Date Rated,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors
        tt1375666,9,2020-03-15,"Inception","Inception",https://www.imdb.com/title/tt1375666,Movie,8.8,148,2010,"Action, Sci-Fi",2500000,"2010-07-16","Christopher Nolan"
        """

        let report = try await importer.importCSVs(watchlist: watchlistCSV, ratings: ratingsCSV, checkins: checkinsCSV)
        XCTAssertEqual(report.addedCount, 2)
        XCTAssertEqual(report.updatedCount, 0)

        let snapshot = try store.loadAll()
        XCTAssertEqual(snapshot.items.count, 2)
        XCTAssertTrue(snapshot.queueOrder.isEmpty) // Matrix was checked in, so no longer queued

        let inception = try XCTUnwrap(snapshot.items.first { $0.item.ids["imdb"] == "tt1375666" }?.item)
        XCTAssertEqual(inception.status, .done)
        XCTAssertEqual(inception.rating, Rating(value: 9, scale: 10, origin: .imdb))
        // Exactly 2 day-precision completions from checkins, NO extra .unknown attempt from ratings!
        XCTAssertEqual(inception.attempts, [
            Attempt(start: .unknown, end: .day(CalendarDate(year: 2020, month: 3, day: 14)), outcome: .finished, origin: .imdb),
            Attempt(start: .unknown, end: .day(CalendarDate(year: 2024, month: 8, day: 10)), outcome: .finished, origin: .imdb),
        ])

        let matrix = try XCTUnwrap(snapshot.items.first { $0.item.ids["imdb"] == "tt0133093" }?.item)
        XCTAssertEqual(matrix.status, .done)
        XCTAssertFalse(matrix.queued)
        XCTAssertEqual(matrix.added, CalendarDate(year: 2021, month: 2, day: 1))
        XCTAssertEqual(matrix.attempts, [
            Attempt(start: .unknown, end: .day(CalendarDate(year: 2023, month: 11, day: 5)), outcome: .finished, origin: .imdb),
        ])
    }

    // MARK: - Slice 3: Episode rows resolve to parent series and never create standalone items

    func testEpisodeRowsResolveToParentSeriesRollIntoCheckinsAndNeverOverwriteSeriesRating() async throws {
        let root = try makeTempDir()
        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)
        let store = LibraryStore(root: root)

        let importer = makeImporter(root: root, today: fixedToday) { request in
            let url = request.url!
            switch url.path {
            // Series 1: Game of Thrones (tt0944947) + Episodes tt1480055 (S1E1), tt1668746 (S1E2)
            case "/3/find/tt0944947":
                return (Data(#"{"movie_results":[],"tv_results":[{"id":1399}],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/find/tt1480055":
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[{"id":63056,"show_id":1399}]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/find/tt1668746":
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[{"id":63057,"show_id":1399}]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/tv/1399":
                return (Data(#"{"id":1399,"name":"Game of Thrones","first_air_date":"2011-04-17","number_of_episodes":73,"status":"Ended","in_production":false,"created_by":[{"name":"David Benioff"}],"external_ids":{"imdb_id":"tt0944947"}}"#.utf8), MockHTTPFetcher.okResponse(url: url))

            // Series 2: Chernobyl (tt7366338) + Episode tt9166672
            case "/3/find/tt9166672":
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[{"id":160000,"show_id":87108}]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/tv/87108":
                return (Data(#"{"id":87108,"name":"Chernobyl","first_air_date":"2019-05-06","number_of_episodes":5,"status":"Ended","in_production":false,"created_by":[{"name":"Craig Mazin"}],"external_ids":{"imdb_id":"tt7366338"}}"#.utf8), MockHTTPFetcher.okResponse(url: url))

            // Series 3: Severance (tt11280740) via episode in watchlist tt14084440
            case "/3/find/tt14084440":
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[{"id":250000,"show_id":95396}]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            case "/3/tv/95396":
                return (Data(#"{"id":95396,"name":"Severance","first_air_date":"2022-02-18","number_of_episodes":19,"status":"Returning Series","in_production":true,"created_by":[{"name":"Dan Erickson"}],"external_ids":{"imdb_id":"tt11280740"}}"#.utf8), MockHTTPFetcher.okResponse(url: url))

            default:
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            }
        }

        // Watchlist has an episode (tvEpisode casing) -> maps to parent series Severance
        let watchlistCSV = """
        Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt14084440,2024-02-10,2024-02-10,,"Good News About Hell","Good News About Hell",https://www.imdb.com/title/tt14084440/,tvEpisode,8.9,57,2022,"Drama, Mystery",10000,2022-02-18,"Ben Stiller",,
        """

        // Two episodes of GoT checked in on 2024-04-01 -> one in-progress attempt started that day
        let checkinsCSV = """
        Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt1480055,2024-04-01,2024-04-01,,"Winter Is Coming","Winter Is Coming",https://www.imdb.com/title/tt1480055/,TV Episode,8.9,62,2011,"Action, Adventure, Drama",50000,2011-04-17,"Tim Van Patten",,
        2,tt1668746,2024-04-01,2024-04-01,,"The Kingsroad","The Kingsroad",https://www.imdb.com/title/tt1668746/,TV Episode,8.6,56,2011,"Action, Adventure, Drama",40000,2011-04-24,"Tim Van Patten",,
        """

        // Episode row listed BEFORE series row for GoT: the series' own rating (9) is used, never the episode's (6).
        // An episode rating alone (Chernobyl, 10) never becomes the series rating.
        let ratingsCSV = """
        Const,Your Rating,Date Rated,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors
        tt1480055,6,2024-04-02,"Winter Is Coming","Winter Is Coming",https://www.imdb.com/title/tt1480055,TV Episode,8.9,62,2011,"Drama",50000,2011-04-17,"Tim Van Patten"
        tt0944947,9,2024-05-01,"Game of Thrones","Game of Thrones",https://www.imdb.com/title/tt0944947,TV Series,9.2,57,2011,"Drama",2200000,2011-04-17,
        tt9166672,10,2024-06-15,"1:23:45","1:23:45",https://www.imdb.com/title/tt9166672,TV Episode,9.4,58,2019,"Drama",60000,2019-05-06,"Johan Renck"
        """

        let report = try await importer.importCSVs(watchlist: watchlistCSV, ratings: ratingsCSV, checkins: checkinsCSV)
        XCTAssertEqual(report.addedCount, 3)
        XCTAssertEqual(report.updatedCount, 0)

        let snapshot = try store.loadAll()
        // Only the 3 parent series exist; ZERO standalone episode items!
        XCTAssertEqual(snapshot.items.count, 3)
        XCTAssertTrue(snapshot.items.allSatisfy { $0.item.type == .series })

        let got = try XCTUnwrap(snapshot.items.first { $0.item.ids["tmdb"] == "1399" }?.item)
        XCTAssertEqual(got.title, "Game of Thrones")
        XCTAssertEqual(got.ids["imdb"], "tt0944947")
        XCTAssertEqual(got.rating, Rating(value: 9, scale: 10, origin: .imdb))
        // Episode check-ins start the series; they never finish it.
        XCTAssertEqual(got.attempts, [
            Attempt(start: .day(CalendarDate(year: 2024, month: 4, day: 1)), origin: .imdb)
        ])
        XCTAssertEqual(got.status, .inProgress)

        // A rated episode means an episode was watched, on a day IMDb does not record; its rating is not the series'.
        let chernobyl = try XCTUnwrap(snapshot.items.first { $0.item.ids["tmdb"] == "87108" }?.item)
        XCTAssertEqual(chernobyl.title, "Chernobyl")
        XCTAssertEqual(chernobyl.ids["imdb"], "tt7366338")
        XCTAssertNil(chernobyl.rating)
        XCTAssertEqual(chernobyl.attempts, [
            Attempt(start: .unknown, origin: .imdb)
        ])

        let severance = try XCTUnwrap(snapshot.items.first { $0.item.ids["tmdb"] == "95396" }?.item)
        XCTAssertEqual(severance.title, "Severance")
        XCTAssertEqual(severance.ids["imdb"], "tt11280740")
        XCTAssertEqual(severance.status, .queued)
        XCTAssertEqual(severance.added, CalendarDate(year: 2024, month: 2, day: 10))
    }

    private static let gameOfThronesHandler: MockHTTPFetcher.Handler = { request in
        let url = request.url!
        switch url.path {
        case "/3/find/tt1480055":
            return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[{"id":63056,"show_id":1399}]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        case "/3/find/tt1668746":
            return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[{"id":63057,"show_id":1399}]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        case "/3/tv/1399":
            return (Data(#"{"id":1399,"name":"Game of Thrones","first_air_date":"2011-04-17","number_of_episodes":73,"status":"Ended","in_production":false,"created_by":[{"name":"David Benioff"}],"external_ids":{"imdb_id":"tt0944947"}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        default:
            return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        }
    }

    func testEpisodeCheckinsExtendTheOwnersSeriesWatchBackToTheEarliestEpisodeWithoutTouchingTheirData() async throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        _ = try store.addItem(ItemDocument(item: Item(
            type: .series, title: "Game of Thrones", ids: ["tmdb": "1399", "imdb": "tt0944947"],
            added: CalendarDate(year: 2024, month: 1, day: 1), queued: true,
            attempts: [Attempt(start: .day(CalendarDate(year: 2024, month: 5, day: 1)), origin: .cairn)]
        )), queuePosition: .bottom)
        let importer = makeImporter(root: root, handler: Self.gameOfThronesHandler)
        let checkins = """
        \(Self.listHeader)
        1,tt1668746,2024-04-08,2024-04-08,,"The Kingsroad","The Kingsroad",https://www.imdb.com/title/tt1668746/,TV Episode,8.6,56,2011,"Drama",1,2011-04-24,"Tim Van Patten",,
        2,tt1480055,2024-04-01,2024-04-01,,"Winter Is Coming","Winter Is Coming",https://www.imdb.com/title/tt1480055/,TV Episode,8.9,62,2011,"Drama",1,2011-04-17,"Tim Van Patten",,
        """
        let ratings = """
        \(Self.ratingsHeader)
        tt1480055,6,2024-04-02,"Winter Is Coming","Winter Is Coming",https://www.imdb.com/title/tt1480055,TV Episode,8.9,62,2011,"Drama",1,2011-04-17,"Tim Van Patten"
        """

        let first = try await importer.importCSVs(ratings: ratings, checkins: checkins)
        XCTAssertEqual(first.updatedCount, 1)
        let series = try XCTUnwrap(try store.loadAll().items.first?.item)
        XCTAssertEqual(series.attempts, [Attempt(start: .day(CalendarDate(year: 2024, month: 4, day: 1)), origin: .cairn)])
        XCTAssertNil(series.rating)
        XCTAssertTrue(series.queued)

        let again = try await importer.importCSVs(ratings: ratings, checkins: checkins)
        XCTAssertEqual(again.updatedCount, 0)
    }

    func testEpisodeCheckinsAddNothingOnceTheOwnerHasFinishedTheImportedWatch() async throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        let finishedWatch = Attempt(
            start: .day(CalendarDate(year: 2024, month: 4, day: 1)), end: .day(CalendarDate(year: 2024, month: 6, day: 1)),
            outcome: .finished, origin: .imdb
        )
        _ = try store.addItem(ItemDocument(item: Item(
            type: .series, title: "Game of Thrones", ids: ["tmdb": "1399", "imdb": "tt0944947"],
            added: CalendarDate(year: 2024, month: 1, day: 1), attempts: [finishedWatch]
        )))
        let importer = makeImporter(root: root, handler: Self.gameOfThronesHandler)
        let checkins = """
        \(Self.listHeader)
        1,tt1480055,2024-04-01,2024-04-01,,"Winter Is Coming","Winter Is Coming",https://www.imdb.com/title/tt1480055/,TV Episode,8.9,62,2011,"Drama",1,2011-04-17,"Tim Van Patten",,
        """
        let report = try await importer.importCSVs(checkins: checkins)
        XCTAssertEqual(report.updatedCount, 0)
        XCTAssertEqual(try store.loadAll().items.first?.item.attempts, [finishedWatch])
    }

    // MARK: - Slice 4: Unmatched rows -> Imports/imdb-<date>.yaml & resolution

    func testUnmatchedRowsGoToReviewListNeverCreatingStandaloneEpisodesAndCanBeResolvedOrSkipped() async throws {
        let root = try makeTempDir()
        let fixedToday = CalendarDate(year: 2026, month: 11, day: 24)
        let store = LibraryStore(root: root)

        let importer = makeImporter(root: root, today: fixedToday) { request in
            let url = request.url!
            switch url.path {
            case "/3/movie/9001":
                return (Data(#"{"id":9001,"title":"Obscure Indie Film","release_date":"2021-03-10","runtime":94,"external_ids":{},"credits":{"crew":[{"name":"Alex Director","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            default:
                return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            }
        }

        let watchlistCSV = """
        Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt9000001,2024-01-05,2024-01-05,,"Obscure Indie Film","Obscure Indie Film",https://www.imdb.com/title/tt9000001/,Movie,7.0,94,2021,"Drama",50,2021-03-10,"Alex Director",,
        2,tt9000003,2024-02-01,2024-02-01,,"Lost Episode","Lost Episode",https://www.imdb.com/title/tt9000003/,TV Episode,8.0,45,2020,"Drama",20,2020-01-01,"Some Director",,
        """

        let checkinsCSV = """
        Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated
        1,tt9000001,2024-06-12,2024-06-12,,"Obscure Indie Film","Obscure Indie Film",https://www.imdb.com/title/tt9000001/,Movie,7.0,94,2021,"Drama",50,2021-03-10,"Alex Director",8,2024-06-13
        """

        let ratingsCSV = """
        Const,Your Rating,Date Rated,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors
        tt9000001,8,2024-06-13,"Obscure Indie Film","Obscure Indie Film",https://www.imdb.com/title/tt9000001,Movie,7.0,94,2021,"Drama",50,2021-03-10,"Alex Director"
        tt9000002,7,2024-07-01,"Unmatched Miniseries","Unmatched Miniseries",https://www.imdb.com/title/tt9000002,TV Mini Series,7.5,300,2018,"Crime",100,2018-05-01,
        """

        let report = try await importer.importCSVs(watchlist: watchlistCSV, ratings: ratingsCSV, checkins: checkinsCSV)
        XCTAssertEqual(report.addedCount, 0)
        XCTAssertEqual(report.reviewCount, 3)
        let reviewURL = try XCTUnwrap(report.reviewListURL)
        XCTAssertEqual(reviewURL.lastPathComponent, "imdb-2026-11-24.yaml")

        // Unmatched episode NEVER became a standalone item
        XCTAssertTrue(try store.loadAll().items.isEmpty)

        let reviewStore = ReviewListStore(libraryRoot: root)
        let list = try reviewStore.load(at: reviewURL)
        XCTAssertEqual(list.service, "imdb")
        XCTAssertEqual(list.rows.map(\.rowKey), ["tt9000001", "tt9000003", "tt9000002"])

        // 1. Resolve tt9000001 with TMDB search candidate (needsLookup: true -> hydrates via /3/movie/9001)
        let row1 = try XCTUnwrap(list.rows.first { $0.rowKey == "tt9000001" })
        let stubCandidate = MatchCandidate(
            type: .film,
            title: "Obscure Indie Film",
            year: 2021,
            ids: ["tmdb": "9001"],
            matchSource: "tmdb",
            needsLookup: true
        )
        let resolved1 = try await importer.resolveRowWithMatch(row1, candidate: stubCandidate, in: reviewURL)
        XCTAssertEqual(resolved1.item.ids["tmdb"], "9001")
        XCTAssertEqual(resolved1.item.ids["imdb"], "tt9000001")
        XCTAssertEqual(resolved1.item.rating, Rating(value: 8, scale: 10, origin: .imdb))
        XCTAssertEqual(resolved1.item.status, .done)
        XCTAssertEqual(resolved1.item.attempts, [
            Attempt(start: .unknown, end: .day(CalendarDate(year: 2024, month: 6, day: 12)), outcome: .finished, origin: .imdb)
        ])

        // 2. Resolve tt9000002 by hand as a series
        let row2 = try XCTUnwrap(list.rows.first { $0.rowKey == "tt9000002" })
        let handSeries = try importer.resolveRowByHand(
            row2,
            type: .series,
            title: "Unmatched Miniseries",
            creator: nil,
            year: 2018,
            lengthValue: 6,
            in: reviewURL
        )
        XCTAssertEqual(handSeries.item.type, .series)
        XCTAssertEqual(handSeries.item.ids["imdb"], "tt9000002")
        XCTAssertEqual(handSeries.item.length, ItemLength(value: 6, unit: .episodes))
        XCTAssertEqual(handSeries.item.rating, Rating(value: 7, scale: 10, origin: .imdb))
        XCTAssertEqual(handSeries.item.status, .done)
        XCTAssertEqual(handSeries.item.attempts, [
            Attempt(start: .unknown, end: .unknown, outcome: .finished, origin: .imdb)
        ])

        // 3. Skip tt9000003
        let row3 = try XCTUnwrap(list.rows.first { $0.rowKey == "tt9000003" })
        let afterSkip = try importer.skipRow(row3, in: reviewURL)
        XCTAssertTrue(afterSkip.pendingRows.isEmpty)

        // 4. Re-importing the same files brings back neither the skipped nor the resolved rows,
        //    and adds nothing to the resolved items.
        let again = try await importer.importCSVs(watchlist: watchlistCSV, ratings: ratingsCSV, checkins: checkinsCSV)
        XCTAssertEqual(again.addedCount, 0)
        XCTAssertEqual(again.updatedCount, 0)
        XCTAssertEqual(again.reviewCount, 0)
        XCTAssertNil(again.reviewListURL)
        XCTAssertEqual(try store.loadAll().items.count, 2)
    }

    // MARK: - Slice 5: Re-import follows the Goodreads rules

    private static let inceptionHandler: MockHTTPFetcher.Handler = { request in
        let url = request.url!
        switch url.path {
        case "/3/find/tt1375666":
            return (Data(#"{"movie_results":[{"id":27205}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        case "/3/movie/27205":
            return (Data(#"{"id":27205,"title":"Inception","release_date":"2010-07-15","runtime":148,"external_ids":{"imdb_id":"tt1375666"},"credits":{"crew":[{"name":"Christopher Nolan","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        case "/3/find/tt0133093":
            return (Data(#"{"movie_results":[{"id":603}],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        case "/3/movie/603":
            return (Data(#"{"id":603,"title":"The Matrix","release_date":"1999-03-31","runtime":136,"external_ids":{"imdb_id":"tt0133093"},"credits":{"crew":[{"name":"Lana Wachowski","job":"Director"}]}}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        default:
            return (Data(#"{"movie_results":[],"tv_results":[],"tv_episode_results":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        }
    }

    private static let listHeader = "Position,Const,Created,Modified,Description,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors,Your Rating,Date Rated"
    private static let ratingsHeader = "Const,Your Rating,Date Rated,Title,Original Title,URL,Title Type,IMDb Rating,Runtime (mins),Year,Genres,Num Votes,Release Date,Directors"

    func testReimportAddsOnlyNewCheckinsAndNeverOverwritesOwnerRatingOrEdits() async throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        let importer = makeImporter(root: root, handler: Self.inceptionHandler)

        let firstCheckins = """
        \(Self.listHeader)
        1,tt1375666,2020-03-14,2020-03-14,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action",1,2010-07-16,"Christopher Nolan",9,2020-03-15
        """
        let ratings = """
        \(Self.ratingsHeader)
        tt1375666,9,2020-03-15,"Inception","Inception",https://www.imdb.com/title/tt1375666,Movie,8.8,148,2010,"Action",1,"2010-07-16","Christopher Nolan"
        """
        let first = try await importer.importCSVs(ratings: ratings, checkins: firstCheckins)
        XCTAssertEqual(first.addedCount, 1)

        // The owner re-rates the film in Cairn and writes a note in the body.
        let stored = try XCTUnwrap(try store.loadAll().items.first)
        _ = try store.mutateItem(stored) { $0.rating = Rating(value: 3, scale: 5, origin: .cairn) }

        // A later export: the same check-in, a new check-in, a changed IMDb rating, and the film on the watchlist again.
        let laterCheckins = """
        \(Self.listHeader)
        1,tt1375666,2020-03-14,2020-03-14,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action",1,2010-07-16,"Christopher Nolan",7,2025-01-01
        2,tt1375666,2025-01-01,2025-01-01,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action",1,2010-07-16,"Christopher Nolan",7,2025-01-01
        """
        let laterRatings = """
        \(Self.ratingsHeader)
        tt1375666,7,2025-01-01,"Inception","Inception",https://www.imdb.com/title/tt1375666,Movie,8.8,148,2010,"Action",1,"2010-07-16","Christopher Nolan"
        """
        let laterWatchlist = """
        \(Self.listHeader)
        1,tt1375666,2025-02-01,2025-02-01,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action",1,2010-07-16,"Christopher Nolan",7,2025-01-01
        """
        let second = try await importer.importCSVs(watchlist: laterWatchlist, ratings: laterRatings, checkins: laterCheckins)
        XCTAssertEqual(second.addedCount, 0)
        XCTAssertEqual(second.updatedCount, 1)

        let inception = try XCTUnwrap(try store.loadAll().items.first?.item)
        XCTAssertEqual(inception.rating, Rating(value: 3, scale: 5, origin: .cairn))
        XCTAssertFalse(inception.queued)
        XCTAssertEqual(inception.attempts, [
            Attempt(start: .unknown, end: .day(CalendarDate(year: 2020, month: 3, day: 14)), outcome: .finished, origin: .imdb),
            Attempt(start: .unknown, end: .day(CalendarDate(year: 2025, month: 1, day: 1)), outcome: .finished, origin: .imdb),
        ])

        // Running the same export a third time changes nothing.
        let third = try await importer.importCSVs(watchlist: laterWatchlist, ratings: laterRatings, checkins: laterCheckins)
        XCTAssertEqual(third.addedCount, 0)
        XCTAssertEqual(third.updatedCount, 0)
        XCTAssertEqual(try store.loadAll().items.first?.item.attempts.count, 2)
    }

    func testRatedTitleTheOwnerAlreadyFinishedGetsNoExtraUnknownAttempt() async throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        let finished = Attempt(start: .unknown, end: .day(CalendarDate(year: 2019, month: 6, day: 1)), outcome: .finished, origin: .cairn)
        _ = try store.addItem(ItemDocument(item: Item(
            type: .film, title: "Inception", ids: ["imdb": "tt1375666"],
            added: CalendarDate(year: 2019, month: 1, day: 1), attempts: [finished]
        )))
        let importer = makeImporter(root: root, handler: Self.inceptionHandler)

        let ratings = """
        \(Self.ratingsHeader)
        tt1375666,9,2020-03-15,"Inception","Inception",https://www.imdb.com/title/tt1375666,Movie,8.8,148,2010,"Action",1,"2010-07-16","Christopher Nolan"
        """
        let report = try await importer.importCSVs(ratings: ratings)
        XCTAssertEqual(report.updatedCount, 1)

        let item = try XCTUnwrap(try store.loadAll().items.first?.item)
        XCTAssertEqual(item.attempts, [finished])
        XCTAssertEqual(item.rating, Rating(value: 9, scale: 10, origin: .imdb))
    }

    func testIgnoredIDsAreSkipped() async throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()
        var config = try store.configStore.load()
        config.ignoredIDs = ["imdb": ["tt1375666"], "tmdb": ["603"]]
        try store.configStore.save(config)
        let importer = makeImporter(root: root, handler: Self.inceptionHandler)

        let watchlist = """
        \(Self.listHeader)
        1,tt1375666,2021-01-01,2021-01-01,,"Inception","Inception",https://www.imdb.com/title/tt1375666/,Movie,8.8,148,2010,"Action",1,2010-07-16,"Christopher Nolan",,
        2,tt0133093,2021-02-01,2021-02-01,,"The Matrix","The Matrix",https://www.imdb.com/title/tt0133093/,Movie,8.7,136,1999,"Action",1,1999-03-31,"Lana Wachowski",,
        """
        let report = try await importer.importCSVs(watchlist: watchlist)
        XCTAssertEqual(report.addedCount, 0)
        XCTAssertEqual(report.skippedCount, 2)
        XCTAssertTrue(try store.loadAll().items.isEmpty)
    }

    // MARK: - Slice 6: Files on disk, any of which may be missing

    func testImportFilesReadsOnlyTheExportFilesPresentInAFolder() async throws {
        let root = try makeTempDir()
        let exportDir = try makeTempDir()
        try """
        \(Self.ratingsHeader)
        tt1375666,9,2020-03-15,"Inception","Inception",https://www.imdb.com/title/tt1375666,Movie,8.8,148,2010,"Action",1,"2010-07-16","Christopher Nolan"
        """.write(to: exportDir.appendingPathComponent("ratings.csv"), atomically: true, encoding: .utf8)
        try "Position,Const\n1,tt0133093\n".write(
            to: exportDir.appendingPathComponent("My Favourite Films.csv"), atomically: true, encoding: .utf8
        )

        let importer = makeImporter(root: root, handler: Self.inceptionHandler)
        let report = try await importer.importFiles(at: [exportDir])
        XCTAssertEqual(report.addedCount, 1)

        let items = try LibraryStore(root: root).loadAll().items.map(\.item)
        XCTAssertEqual(items.map(\.title), ["Inception"])
        XCTAssertEqual(items.first?.status, .done)
    }

    func testImportFilesWithoutAnyExportFileThrows() async throws {
        let root = try makeTempDir()
        let other = try makeTempDir().appendingPathComponent("goodreads_library_export.csv")
        try "Book Id,Title\n1,Dune\n".write(to: other, atomically: true, encoding: .utf8)

        let importer = makeImporter(root: root, handler: Self.inceptionHandler)
        do {
            _ = try await importer.importFiles(at: [other])
            XCTFail("Expected noRecognizedCSVFiles")
        } catch let error as IMDbImportError {
            XCTAssertEqual(error, .noRecognizedCSVFiles)
        }
    }
}

private final class MockHTTPFetcher: HTTPFetching, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var requests: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var recordedRequests: [URLRequest] {
        lock.withLock { requests }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        return try await handler(request)
    }

    static func okResponse(url: URL, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
    }
}
