import Foundation
import CairnModel

/// MusicBrainz + Cover Art Archive metadata source for albums (spec §5).
public struct MusicBrainzClient: MetadataSource, Sendable {
    public let id = "musicbrainz"
    public let displayName = "MusicBrainz"
    public let supportedTypes: Set<ItemType> = [.album]

    private let fetcher: any HTTPFetching
    private let rateLimiter: RateLimiter
    private let userAgent: String

    public init(
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        rateLimiter: RateLimiter = RateLimiter(),
        userAgent: String = RateLimiter.musicBrainzUserAgent
    ) {
        self.fetcher = fetcher
        self.rateLimiter = rateLimiter
        self.userAgent = userAgent
    }

    public func search(query: String) async throws -> [MatchCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release-group/")!
        components.queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        guard let url = components.url else {
            throw MetadataError.invalidURL(trimmed)
        }

        let data = try await getData(from: url)
        let response = try decode(ReleaseGroupSearchResponse.self, from: data)
        return response.releaseGroups.compactMap { makeCandidate(from: $0) }
    }

    public func lookup(id rawID: String) async throws -> MatchCandidate? {
        if let kind = Self.extractLookupTarget(from: rawID) {
            switch kind {
            case .releaseGroup(let mbid):
                guard let url = URL(string: "https://musicbrainz.org/ws/2/release-group/\(mbid)?inc=artists+genres+tags&fmt=json") else {
                    throw MetadataError.invalidURL(rawID)
                }
                guard let data = try await getOptionalData(from: url) else {
                    return nil
                }
                let releaseGroup = try decode(ReleaseGroupDoc.self, from: data)
                return makeCandidate(from: releaseGroup)

            case .release(let mbid):
                return try await lookupRelease(mbid: mbid)
            }
        }
        return nil
    }

    /// An album matched from a release link can hold a release ID instead of a release group ID.
    public func details(type: ItemType, ids: [String: String]) async throws -> MetadataDetails? {
        guard let mbid = ids["musicbrainz"] else { return nil }
        var album = try await lookup(id: mbid)
        if album == nil { album = try await lookup(id: "release:\(mbid)") }
        return album.map { MetadataDetails(genres: $0.genres) }
    }

    public func resolve(query: String) async throws -> MetadataSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .candidates([]) }

        if let target = Self.extractURLTarget(fromURLString: trimmed) {
            let idArg: String = switch target {
            case .releaseGroup(let mbid): mbid
            case .release(let mbid): "release:\(mbid)"
            }
            if let candidate = try await lookup(id: idArg) {
                return .directMatch(candidate)
            }
        }

        return .candidates(try await search(query: trimmed))
    }

    private func lookupRelease(mbid: String) async throws -> MatchCandidate? {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/release/\(mbid)?inc=release-groups+artists+genres+tags&fmt=json") else {
            throw MetadataError.invalidURL(mbid)
        }
        guard let data = try await getOptionalData(from: url) else {
            return nil
        }
        let release = try decode(ReleaseDoc.self, from: data)
        if let rg = release.releaseGroup,
           let rgID = rg.id?.trimmingCharacters(in: .whitespacesAndNewlines),
           UUID(uuidString: rgID) != nil {
            let mergedRG = ReleaseGroupDoc(
                id: rgID.lowercased(),
                title: rg.title ?? release.title,
                firstReleaseDate: rg.firstReleaseDate ?? release.date,
                artistCredit: rg.artistCredit ?? release.artistCredit,
                genres: rg.genres?.isEmpty == false ? rg.genres : release.genres,
                tags: rg.tags?.isEmpty == false ? rg.tags : release.tags
            )
            if let candidate = makeCandidate(from: mergedRG) {
                return candidate
            }
        }

        guard let relID = release.id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !relID.isEmpty,
              let title = release.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }
        return MatchCandidate(
            type: .album,
            title: title,
            creator: Self.formatArtistCredit(release.artistCredit),
            year: Self.extractYear(from: release.date),
            length: nil,
            ids: ["musicbrainz": relID.lowercased()],
            link: URL(string: "https://musicbrainz.org/release/\(relID.lowercased())"),
            coverURL: URL(string: "https://coverartarchive.org/release/\(relID.lowercased())/front-500"),
            matchSource: id,
            needsLookup: false,
            genres: Self.genres(release.genres, tags: release.tags)
        )
    }

    // MARK: - Networking

    private func getData(from url: URL) async throws -> Data {
        try await rateLimiter.waitIfNeeded(for: url)
        let request = makeRequest(for: url)
        let (data, response) = try await fetcher.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    private func getOptionalData(from url: URL) async throws -> Data? {
        try await rateLimiter.waitIfNeeded(for: url)
        let request = makeRequest(for: url)
        let (data, response) = try await fetcher.data(for: request)
        if response.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(response.statusCode) else {
            throw MetadataError.httpStatus(response.statusCode)
        }
        return data
    }

    private func makeRequest(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    // MARK: - Decoding & Mapping

    private struct ReleaseGroupSearchResponse: Decodable {
        let releaseGroups: [ReleaseGroupDoc]

        enum CodingKeys: String, CodingKey {
            case releaseGroups = "release-groups"
        }
    }

    private struct Tag: Decodable {
        let name: String?
        let count: Int?
    }

    private struct ReleaseGroupDoc: Decodable {
        struct ArtistCredit: Decodable {
            struct ArtistRef: Decodable {
                let name: String?
            }
            let name: String?
            let joinphrase: String?
            let artist: ArtistRef?
        }

        let id: String?
        let title: String?
        let firstReleaseDate: String?
        let artistCredit: [ArtistCredit]?
        let genres: [Tag]?
        let tags: [Tag]?

        enum CodingKeys: String, CodingKey {
            case id
            case title
            case firstReleaseDate = "first-release-date"
            case artistCredit = "artist-credit"
            case genres
            case tags
        }
    }

    private struct ReleaseDoc: Decodable {
        let id: String?
        let title: String?
        let date: String?
        let artistCredit: [ReleaseGroupDoc.ArtistCredit]?
        let releaseGroup: ReleaseGroupDoc?
        let genres: [Tag]?
        let tags: [Tag]?

        enum CodingKeys: String, CodingKey {
            case id
            case title
            case date
            case artistCredit = "artist-credit"
            case genres
            case tags
            case releaseGroup = "release-group"
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MetadataError.decodingFailed(error.localizedDescription)
        }
    }

    private func makeCandidate(from doc: ReleaseGroupDoc) -> MatchCandidate? {
        guard let mbid = doc.id?.trimmingCharacters(in: .whitespacesAndNewlines),
              !mbid.isEmpty,
              let title = doc.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }

        return MatchCandidate(
            type: .album,
            title: title,
            creator: Self.formatArtistCredit(doc.artistCredit),
            year: Self.extractYear(from: doc.firstReleaseDate),
            length: nil,
            ids: ["musicbrainz": mbid],
            link: URL(string: "https://musicbrainz.org/release-group/\(mbid)"),
            coverURL: URL(string: "https://coverartarchive.org/release-group/\(mbid)/front-500"),
            matchSource: id,
            needsLookup: false,
            genres: Self.genres(doc.genres, tags: doc.tags)
        )
    }

    /// Curated genres, or free-form tags when an album has none; most votes first, without downvoted ones.
    private static func genres(_ genres: [Tag]?, tags: [Tag]?) -> [String] {
        let chosen = genres?.isEmpty == false ? genres : tags
        let ranked = (chosen ?? [])
            .filter { ($0.count ?? 0) >= 0 }
            .sorted { ($0.count ?? 0, $1.name ?? "") > ($1.count ?? 0, $0.name ?? "") }
        return MetadataText.genres(ranked.compactMap(\.name))
    }

    private static func formatArtistCredit(_ credits: [ReleaseGroupDoc.ArtistCredit]?) -> String? {
        guard let credits, !credits.isEmpty else { return nil }
        var combined = ""
        for (index, credit) in credits.enumerated() {
            let name = (credit.name ?? credit.artist?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            combined += name
            if let join = credit.joinphrase {
                combined += join
            } else if index < credits.count - 1 {
                combined += ", "
            }
        }
        let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func extractYear(from dateString: String?) -> Int? {
        guard let dateString else { return nil }
        let pattern = #"\b(1[0-9]{3}|20[0-9]{2})\b"#
        guard let range = dateString.range(of: pattern, options: .regularExpression) else {
            return nil
        }
        return Int(dateString[range])
    }

    private enum LookupTarget {
        case releaseGroup(String)
        case release(String)
    }

    private static func extractLookupTarget(from raw: String) -> LookupTarget? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let fromURL = extractURLTarget(fromURLString: trimmed) {
            return fromURL
        }
        if trimmed.lowercased().hasPrefix("release:") {
            let mbid = String(trimmed.dropFirst("release:".count))
            return UUID(uuidString: mbid) != nil ? .release(mbid.lowercased()) : nil
        }
        return UUID(uuidString: trimmed) != nil ? .releaseGroup(trimmed.lowercased()) : nil
    }

    private static func extractURLTarget(fromURLString raw: String) -> LookupTarget? {
        guard let url = URL(string: raw),
              let host = url.host?.lowercased(),
              host == "musicbrainz.org" || host.hasSuffix(".musicbrainz.org") else {
            return nil
        }
        let parts = url.pathComponents
        if let idx = parts.firstIndex(of: "release-group"), idx + 1 < parts.count {
            let candidate = parts[idx + 1]
            if UUID(uuidString: candidate) != nil {
                return .releaseGroup(candidate.lowercased())
            }
        }
        if let idx = parts.firstIndex(of: "release"), idx + 1 < parts.count {
            let candidate = parts[idx + 1]
            if UUID(uuidString: candidate) != nil {
                return .release(candidate.lowercased())
            }
        }
        return nil
    }
}
