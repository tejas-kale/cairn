import Foundation
import CairnModel

/// Podcast metadata source: discovers `feedUrl` via iTunes Search API, then parses the show's RSS feed (spec §5).
public struct PodcastClient: MetadataSource, Sendable {
    public let id = "podcast"
    public let displayName = "Podcasts"
    public let supportedTypes: Set<ItemType> = [.podcast]

    private let fetcher: any HTTPFetching
    private let rateLimiter: RateLimiter
    private let userAgent: String
    private let feedParser = PodcastFeedParser()

    public init(
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        rateLimiter: RateLimiter = RateLimiter(),
        userAgent: String = RateLimiter.openLibraryUserAgent
    ) {
        self.fetcher = fetcher
        self.rateLimiter = rateLimiter
        self.userAgent = userAgent
    }

    public func search(query: String) async throws -> [MatchCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "term", value: trimmed),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(trimmed)
        }

        let data = try await getData(from: url)
        let response = try decode(ITunesSearchResponse.self, from: data)
        return response.results.compactMap { makeUnhydratedCandidate(from: $0) }
    }

    public func lookup(id rawFeedURL: String) async throws -> MatchCandidate? {
        let trimmed = rawFeedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let feedURL = URL(string: trimmed),
              let scheme = feedURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        guard let data = try await getOptionalData(from: feedURL) else {
            return nil
        }

        let metadata = try feedParser.parse(data: data, feedURL: feedURL)
        return MatchCandidate(
            type: .podcast,
            title: metadata.title,
            creator: metadata.creator,
            year: nil,
            length: metadata.episodeCount > 0 ? ItemLength(value: metadata.episodeCount, unit: .episodes) : nil,
            ids: ["feed_url": feedURL.absoluteString],
            link: metadata.link ?? feedURL,
            coverURL: metadata.coverURL,
            matchSource: id,
            needsLookup: false,
            boundedRun: metadata.boundedRun,
            summary: MetadataText.summary(metadata.summary),
            genres: MetadataText.genres(metadata.categories)
        )
    }

    public func resolve(query: String) async throws -> MetadataSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .candidates([]) }

        if let applePodcastID = Self.extractApplePodcastID(fromURLString: trimmed),
           let feedURL = try await lookupFeedURL(forApplePodcastID: applePodcastID),
           let candidate = try await lookup(id: feedURL) {
            return .directMatch(candidate)
        }

        return .candidates(try await search(query: trimmed))
    }

    // MARK: - Helpers

    private func lookupFeedURL(forApplePodcastID podcastID: String) async throws -> String? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: podcastID),
            URLQueryItem(name: "entity", value: "podcast"),
        ]
        guard let url = components.url else { return nil }
        guard let data = try await getOptionalData(from: url) else { return nil }
        let response = try decode(ITunesSearchResponse.self, from: data)
        return response.results.first?.feedUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func getData(from url: URL) async throws -> Data {
        try await rateLimiter.waitIfNeeded(for: url)
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetcher.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    private func getOptionalData(from url: URL) async throws -> Data? {
        try await rateLimiter.waitIfNeeded(for: url)
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await fetcher.data(for: request)
        if response.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    // MARK: - Decoding & Mapping

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesPodcastDoc]
    }

    private struct ITunesPodcastDoc: Decodable {
        let collectionName: String?
        let artistName: String?
        let feedUrl: String?
        let genres: [String]?
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MetadataError.decodingFailed(error.localizedDescription)
        }
    }

    private func makeUnhydratedCandidate(from doc: ITunesPodcastDoc) -> MatchCandidate? {
        guard let rawFeedURL = doc.feedUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              let feedURL = URL(string: rawFeedURL),
              let scheme = feedURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let title = doc.collectionName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        let creator = doc.artistName?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strictly omit Apple's artworkUrl600 — artwork must come from the show's RSS feed (spec §5).
        return MatchCandidate(
            type: .podcast,
            title: title,
            creator: creator?.isEmpty == true ? nil : creator,
            year: nil,
            length: nil,
            ids: ["feed_url": feedURL.absoluteString],
            link: feedURL,
            coverURL: nil,
            matchSource: id,
            needsLookup: true,
            // Apple lists "Podcasts" as a genre of every show.
            genres: MetadataText.genres((doc.genres ?? []).filter { $0 != "Podcasts" })
        )
    }

    private static func extractApplePodcastID(fromURLString raw: String) -> String? {
        guard let url = URL(string: raw),
              let host = url.host?.lowercased(),
              host == "podcasts.apple.com" || host.hasSuffix(".podcasts.apple.com") else {
            return nil
        }
        let pattern = #"id([0-9]+)"#
        for component in url.pathComponents {
            if let range = component.range(of: pattern, options: .regularExpression) {
                let matched = String(component[range])
                return String(matched.dropFirst(2))
            }
        }
        return nil
    }
}
