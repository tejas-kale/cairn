import Foundation
import CairnModel

/// TMDB metadata source for films and TV series (spec §5).
public struct TMDBClient: MetadataSource, Sendable {
    public let id = "tmdb"
    public let displayName = "TMDB"
    public let supportedTypes: Set<ItemType> = [.film, .series]

    private let apiKey: String
    private let fetcher: any HTTPFetching
    private let rateLimiter: RateLimiter
    private let today: @Sendable () -> CalendarDate

    public init(
        apiKey: String,
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        rateLimiter: RateLimiter = RateLimiter(),
        today: @escaping @Sendable () -> CalendarDate = { .today() }
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fetcher = fetcher
        self.rateLimiter = rateLimiter
        self.today = today
    }

    public func search(query: String) async throws -> [MatchCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else { return [] }

        var components = URLComponents(string: "https://api.themoviedb.org/3/search/multi")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "include_adult", value: "false"),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(trimmed)
        }

        let data = try await getData(from: url)
        let response = try decode(MultiSearchResponse.self, from: data)
        return response.results.compactMap { makeSearchCandidate(from: $0) }
    }

    public func resolve(query: String) async throws -> MetadataSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else { return .candidates([]) }

        if let (kind, numericID) = Self.parseTypedID(trimmed) {
            let candidate: MatchCandidate? = switch kind {
            case .film: try await lookupMovie(tmdbID: numericID)
            case .series: try await lookupSeries(tmdbID: numericID)
            }
            if let candidate {
                return .directMatch(candidate)
            }
        }

        if let tconst = Self.extractIMDbTconst(from: trimmed),
           let candidate = try await findByIMDbID(tconst) {
            return .directMatch(candidate)
        }

        return .candidates(try await search(query: trimmed))
    }

    public func lookup(id rawID: String) async throws -> MatchCandidate? {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else { return nil }

        if let (kind, numericID) = Self.parseTypedID(trimmed) {
            switch kind {
            case .film:
                return try await lookupMovie(tmdbID: numericID)
            case .series:
                return try await lookupSeries(tmdbID: numericID)
            }
        }

        if let tconst = Self.extractIMDbTconst(from: trimmed) {
            return try await findByIMDbID(tconst)
        }

        if let numericID = Int(trimmed) {
            if let movie = try await lookupMovie(tmdbID: numericID) {
                return movie
            }
            return try await lookupSeries(tmdbID: numericID)
        }

        return nil
    }

    public func lookup(id rawID: String, type: ItemType) async throws -> MatchCandidate? {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else { return nil }

        if let (kind, numericID) = Self.parseTypedID(trimmed) {
            switch kind {
            case .film:
                return try await lookupMovie(tmdbID: numericID)
            case .series:
                return try await lookupSeries(tmdbID: numericID)
            }
        }

        if let numericID = Int(trimmed) {
            switch type {
            case .film:
                return try await lookupMovie(tmdbID: numericID)
            case .series:
                return try await lookupSeries(tmdbID: numericID)
            default:
                return nil
            }
        }

        return try await lookup(id: trimmed)
    }

    public func lookup(candidate: MatchCandidate) async throws -> MatchCandidate? {
        if let tmdbID = candidate.ids["tmdb"] {
            return try await lookup(id: tmdbID, type: candidate.type)
        }
        for key in candidate.ids.keys.sorted() {
            if let value = candidate.ids[key],
               let hydrated = try await lookup(id: value, type: candidate.type) {
                return hydrated
            }
        }
        return nil
    }

    /// Fetches full details for a TMDB film (`/3/movie/<id>?append_to_response=external_ids,credits`).
    public func lookupMovie(tmdbID: Int) async throws -> MatchCandidate? {
        guard !apiKey.isEmpty else { return nil }
        var components = URLComponents(string: "https://api.themoviedb.org/3/movie/\(tmdbID)")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "append_to_response", value: "external_ids,credits"),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(String(tmdbID))
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let movie = try decode(MovieDetailResponse.self, from: data)
        return makeMovieCandidate(from: movie)
    }

    /// Fetches full details for a TMDB series (`/3/tv/<id>?append_to_response=external_ids`).
    public func lookupSeries(tmdbID: Int) async throws -> MatchCandidate? {
        guard !apiKey.isEmpty else { return nil }
        var components = URLComponents(string: "https://api.themoviedb.org/3/tv/\(tmdbID)")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "append_to_response", value: "external_ids"),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(String(tmdbID))
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let tv = try decode(TVDetailResponse.self, from: data)
        return makeSeriesCandidate(from: tv)
    }

    /// Resolves an IMDb `tconst` (film, series, or episode -> parent series) via `/3/find/<tconst>?external_source=imdb_id`.
    public func findByIMDbID(_ tconst: String) async throws -> MatchCandidate? {
        let trimmed = tconst.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else { return nil }

        var components = URLComponents(string: "https://api.themoviedb.org/3/find/\(trimmed)")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "external_source", value: "imdb_id"),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(trimmed)
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let response = try decode(FindResponse.self, from: data)
        if let movieID = response.movie_results?.first?.id {
            return try await lookupMovie(tmdbID: movieID)
        }
        if let tvID = response.tv_results?.first?.id {
            return try await lookupSeries(tmdbID: tvID)
        }
        if let showID = response.tv_episode_results?.first?.show_id {
            return try await lookupSeries(tmdbID: showID)
        }
        if let showID = response.tv_season_results?.first?.show_id {
            return try await lookupSeries(tmdbID: showID)
        }
        return nil
    }

    // MARK: - Networking

    private func getData(from url: URL) async throws -> Data {
        try await rateLimiter.waitIfNeeded(for: url)
        let request = URLRequest(url: url)
        let (data, response) = try await fetcher.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    private func getOptionalData(from url: URL) async throws -> Data? {
        try await rateLimiter.waitIfNeeded(for: url)
        let request = URLRequest(url: url)
        let (data, response) = try await fetcher.data(for: request)
        if response.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MetadataError.decodingFailed(error.localizedDescription)
        }
    }

    // MARK: - Search Mapping

    private struct MultiSearchResponse: Decodable {
        let results: [MultiSearchResult]
    }

    private struct MultiSearchResult: Decodable {
        let id: Int
        let media_type: String?
        let title: String?
        let original_title: String?
        let release_date: String?
        let name: String?
        let original_name: String?
        let first_air_date: String?
        let poster_path: String?
    }

    private struct Genre: Decodable {
        let name: String?
    }

    private struct ExternalIDs: Decodable {
        let imdb_id: String?
    }

    private struct MovieCredits: Decodable {
        struct CrewMember: Decodable {
            let name: String?
            let job: String?
        }
        let crew: [CrewMember]?
    }

    private struct MovieDetailResponse: Decodable {
        let id: Int
        let title: String?
        let original_title: String?
        let release_date: String?
        let runtime: Int?
        let poster_path: String?
        let imdb_id: String?
        let external_ids: ExternalIDs?
        let credits: MovieCredits?
        let overview: String?
        let genres: [Genre]?
    }

    private struct TVDetailResponse: Decodable {
        struct Creator: Decodable {
            let name: String?
        }
        struct Season: Decodable {
            let season_number: Int?
            let episode_count: Int?
        }
        let id: Int
        let name: String?
        let original_name: String?
        let first_air_date: String?
        let number_of_episodes: Int?
        let number_of_seasons: Int?
        let seasons: [Season]?
        let in_production: Bool?
        let status: String?
        let poster_path: String?
        let created_by: [Creator]?
        let external_ids: ExternalIDs?
        let overview: String?
        let genres: [Genre]?
    }

    private struct FindResponse: Decodable {
        struct IDResult: Decodable {
            let id: Int
        }
        struct ShowChildResult: Decodable {
            let show_id: Int?
        }
        let movie_results: [IDResult]?
        let tv_results: [IDResult]?
        let tv_episode_results: [ShowChildResult]?
        let tv_season_results: [ShowChildResult]?
    }

    private func makeMovieCandidate(from movie: MovieDetailResponse) -> MatchCandidate? {
        guard let title = nonEmpty(movie.title) ?? nonEmpty(movie.original_title) else {
            return nil
        }
        var ids: [String: String] = ["tmdb": String(movie.id)]
        if let imdbID = nonEmpty(movie.external_ids?.imdb_id) ?? nonEmpty(movie.imdb_id) {
            ids["imdb"] = imdbID
        }
        let directors = deduplicatedNames(
            (movie.credits?.crew ?? [])
                .filter { $0.job?.caseInsensitiveCompare("Director") == .orderedSame }
                .compactMap { nonEmpty($0.name) }
        )
        let length: ItemLength? = movie.runtime.flatMap { minutes in
            minutes > 0 ? ItemLength(value: minutes, unit: .minutes) : nil
        }

        return MatchCandidate(
            type: .film,
            title: title,
            creator: directors.isEmpty ? nil : directors.joined(separator: ", "),
            year: Self.extractYear(from: movie.release_date),
            length: length,
            ids: ids,
            link: URL(string: "https://www.themoviedb.org/movie/\(movie.id)"),
            coverURL: Self.posterURL(from: movie.poster_path),
            matchSource: id,
            needsLookup: false,
            refreshed: today(),
            summary: MetadataText.summary(movie.overview),
            genres: MetadataText.genres((movie.genres ?? []).compactMap(\.name))
        )
    }

    private func makeSeriesCandidate(from tv: TVDetailResponse) -> MatchCandidate? {
        guard let title = nonEmpty(tv.name) ?? nonEmpty(tv.original_name) else {
            return nil
        }
        var ids: [String: String] = ["tmdb": String(tv.id)]
        if let imdbID = nonEmpty(tv.external_ids?.imdb_id) {
            ids["imdb"] = imdbID
        }
        let creators = deduplicatedNames(
            (tv.created_by ?? []).compactMap { nonEmpty($0.name) }
        )
        let length: ItemLength? = tv.number_of_episodes.flatMap { episodes in
            episodes > 0 ? ItemLength(value: episodes, unit: .episodes) : nil
        }
        let boundedRun: Bool? = {
            if let status = nonEmpty(tv.status)?.lowercased() {
                if status == "ended" || status == "canceled" || status == "cancelled" {
                    return true
                }
                if status == "returning series" || status == "in production" || status == "planned" {
                    return false
                }
            }
            if let inProduction = tv.in_production {
                return !inProduction
            }
            return nil
        }()

        return MatchCandidate(
            type: .series,
            title: title,
            creator: creators.isEmpty ? nil : creators.joined(separator: ", "),
            year: Self.extractYear(from: tv.first_air_date),
            length: length,
            ids: ids,
            link: URL(string: "https://www.themoviedb.org/tv/\(tv.id)"),
            coverURL: Self.posterURL(from: tv.poster_path),
            matchSource: id,
            needsLookup: false,
            boundedRun: boundedRun,
            seasonEpisodeCounts: Self.seasonEpisodeCounts(from: tv.seasons),
            refreshed: today(),
            summary: MetadataText.summary(tv.overview),
            genres: MetadataText.genres((tv.genres ?? []).compactMap(\.name))
        )
    }

    /// Episodes per numbered season; specials (season 0) and seasons with no episodes yet are skipped.
    private static func seasonEpisodeCounts(from seasons: [TVDetailResponse.Season]?) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for season in seasons ?? [] {
            guard let number = season.season_number, number >= 1,
                  let count = season.episode_count, count >= 1 else { continue }
            counts[number] = count
        }
        return counts
    }

    private func deduplicatedNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names where seen.insert(name).inserted {
            result.append(name)
        }
        return result
    }

    private enum TMDBMediaKind {
        case film
        case series
    }

    private static func parseTypedID(_ raw: String) -> (TMDBMediaKind, Int)? {
        if raw.hasPrefix("movie:"), let num = Int(raw.dropFirst("movie:".count)) {
            return (.film, num)
        }
        if raw.hasPrefix("tv:"), let num = Int(raw.dropFirst("tv:".count)) {
            return (.series, num)
        }
        if let url = URL(string: raw),
           let host = url.host?.lowercased(),
           host == "themoviedb.org" || host.hasSuffix(".themoviedb.org") {
            let parts = url.pathComponents
            if let idx = parts.firstIndex(of: "movie"), idx + 1 < parts.count,
               let num = leadingInt(in: parts[idx + 1]) {
                return (.film, num)
            }
            if let idx = parts.firstIndex(of: "tv"), idx + 1 < parts.count,
               let num = leadingInt(in: parts[idx + 1]) {
                return (.series, num)
            }
        }
        return nil
    }

    private static func leadingInt(in slug: String) -> Int? {
        let digits = slug.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    private static func extractIMDbTconst(from raw: String) -> String? {
        if raw.range(of: #"^tt\d{5,}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return raw.lowercased()
        }
        if let url = URL(string: raw),
           let host = url.host?.lowercased(),
           host == "imdb.com" || host.hasSuffix(".imdb.com") {
            for component in url.pathComponents {
                if component.range(of: #"^tt\d{5,}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    return component.lowercased()
                }
            }
        }
        return nil
    }

    private func makeSearchCandidate(from item: MultiSearchResult) -> MatchCandidate? {
        switch item.media_type {
        case "movie":
            guard let title = nonEmpty(item.title) ?? nonEmpty(item.original_title) else {
                return nil
            }
            return MatchCandidate(
                type: .film,
                title: title,
                year: Self.extractYear(from: item.release_date),
                ids: ["tmdb": String(item.id)],
                link: URL(string: "https://www.themoviedb.org/movie/\(item.id)"),
                coverURL: Self.posterURL(from: item.poster_path),
                matchSource: id,
                needsLookup: true
            )
        case "tv":
            guard let title = nonEmpty(item.name) ?? nonEmpty(item.original_name) else {
                return nil
            }
            return MatchCandidate(
                type: .series,
                title: title,
                year: Self.extractYear(from: item.first_air_date),
                ids: ["tmdb": String(item.id)],
                link: URL(string: "https://www.themoviedb.org/tv/\(item.id)"),
                coverURL: Self.posterURL(from: item.poster_path),
                matchSource: id,
                needsLookup: true
            )
        default:
            return nil
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func posterURL(from path: String?) -> URL? {
        guard let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let normalized = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        return URL(string: "https://image.tmdb.org/t/p/w342\(normalized)")
    }

    private static func extractYear(from dateString: String?) -> Int? {
        guard let dateString else { return nil }
        let trimmed = dateString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        let prefix = String(trimmed.prefix(4))
        guard prefix.allSatisfy(\.isNumber) else { return nil }
        return Int(prefix)
    }
}
