import Foundation
import CairnModel

/// A work a metadata source offers as an item's match (GLOSSARY.md: Match), from a search or lookup.
public struct MatchCandidate: Identifiable, Hashable, Sendable {
    public var type: ItemType
    public var title: String
    public var creator: String?
    public var year: Int?
    public var length: ItemLength?
    public var ids: [String: String]
    public var link: URL?
    public var coverURL: URL?
    public var matchSource: String
    public var needsLookup: Bool
    public var boundedRun: Bool?
    /// Episodes in each season, for a TMDB series (issue #63).
    public var seasonEpisodeCounts: [Int: Int]
    public var refreshed: CalendarDate?
    public var summary: String?
    public var genres: [String]

    public init(
        type: ItemType,
        title: String,
        creator: String? = nil,
        year: Int? = nil,
        length: ItemLength? = nil,
        ids: [String: String] = [:],
        link: URL? = nil,
        coverURL: URL? = nil,
        matchSource: String,
        needsLookup: Bool = false,
        boundedRun: Bool? = nil,
        seasonEpisodeCounts: [Int: Int] = [:],
        refreshed: CalendarDate? = nil,
        summary: String? = nil,
        genres: [String] = []
    ) {
        self.type = type
        self.title = title
        self.creator = creator
        self.year = year
        self.length = length
        self.ids = ids
        self.link = link
        self.coverURL = coverURL
        self.matchSource = matchSource
        self.needsLookup = needsLookup
        self.boundedRun = boundedRun
        self.seasonEpisodeCounts = seasonEpisodeCounts
        self.refreshed = refreshed
        self.summary = summary
        self.genres = genres
    }

    public var id: String {
        if !ids.isEmpty {
            let pairs = ids.keys.sorted().map { "\($0)=\(ids[$0] ?? "")" }.joined(separator: "&")
            return "\(matchSource):\(type.rawValue):\(pairs)"
        }
        return "\(matchSource):\(type.rawValue):\(title):\(creator ?? ""):\(year.map(String.init) ?? "")"
    }

    /// Creates a new `Item` from this matched candidate.
    public func makeItem(
        id: UUID = UUID(),
        added: CalendarDate = .today(),
        reasonAdded: String? = nil,
        tags: [String] = [],
        queued: Bool = false
    ) -> Item {
        Item(
            id: id,
            type: type,
            title: title,
            creator: creator,
            year: year,
            length: length,
            ids: ids,
            boundedRun: boundedRun,
            seasonEpisodeCounts: seasonEpisodeCounts,
            refreshed: resolvedRefreshed(defaultDate: added),
            added: added,
            reasonAdded: reasonAdded,
            tags: tags,
            summary: summary,
            genres: genres,
            link: link,
            queued: queued
        )
    }

    /// Updates an existing (e.g. hand-entered) item in place with this match while preserving identity, attempts, and user fields.
    public func applyingMatch(to existing: Item) -> Item {
        var updated = existing
        updated.type = type
        updated.title = title
        updated.creator = creator ?? existing.creator
        updated.year = year ?? existing.year
        updated.length = length ?? existing.length
        updated.ids = existing.ids.merging(ids) { _, new in new }
        updated.boundedRun = boundedRun ?? existing.boundedRun
        if !seasonEpisodeCounts.isEmpty {
            updated.seasonEpisodeCounts = seasonEpisodeCounts
        }
        updated.refreshed = resolvedRefreshed(defaultDate: .today()) ?? existing.refreshed
        updated.link = link ?? existing.link
        // Matches are refreshed every few months, so what the user already has wins over the source.
        updated.summary = existing.summary ?? summary
        if existing.genres.isEmpty { updated.genres = genres }
        return updated
    }

    private func resolvedRefreshed(defaultDate: CalendarDate) -> CalendarDate? {
        if let refreshed {
            return refreshed
        }
        if matchSource == "tmdb" {
            return defaultDate
        }
        return nil
    }
}

/// Outcome of resolving a user query against one or more metadata sources.
public enum MetadataSearchResult: Hashable, Sendable {
    case candidates([MatchCandidate])
    case directMatch(MatchCandidate)
}

/// Pluggable metadata provider for one or more `ItemType`s (Open Library, TMDB, MusicBrainz, Podcasts).
public protocol MetadataSource: Sendable {
    var id: String { get }
    var displayName: String { get }
    var supportedTypes: Set<ItemType> { get }

    func search(query: String) async throws -> [MatchCandidate]
    func lookup(id: String) async throws -> MatchCandidate?
    func lookup(candidate: MatchCandidate) async throws -> MatchCandidate?
    func resolve(query: String) async throws -> MetadataSearchResult
    /// Summary and genres for the work with these external IDs, or nil when the source does not know it.
    func details(type: ItemType, ids: [String: String]) async throws -> MetadataDetails?
}

extension MetadataSource {
    public func resolve(query: String) async throws -> MetadataSearchResult {
        .candidates(try await search(query: query))
    }

    public func lookup(candidate: MatchCandidate) async throws -> MatchCandidate? {
        for key in candidate.ids.keys.sorted() {
            if let value = candidate.ids[key],
               let hydrated = try await lookup(id: value) {
                return hydrated
            }
        }
        return nil
    }

    public func details(type: ItemType, ids: [String: String]) async throws -> MetadataDetails? {
        let stub = MatchCandidate(type: type, title: "", ids: ids, matchSource: id, needsLookup: true)
        return try await lookup(candidate: stub).map { MetadataDetails(summary: $0.summary, genres: $0.genres) }
    }
}

/// Coordinates searches across registered `MetadataSource` implementations.
public actor MetadataSearchCoordinator {
    public let sources: [any MetadataSource]

    public init(sources: [any MetadataSource]) {
        self.sources = sources
    }

    /// Searches sources matching `typeFilter` (or all sources when `nil`).
    /// If any matching source returns `.directMatch`, returns that directly.
    public func search(query: String, typeFilter: ItemType? = nil) async throws -> MetadataSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .candidates([]) }

        let activeSources = sources.filter { source in
            guard let typeFilter else { return true }
            return source.supportedTypes.contains(typeFilter)
        }
        guard !activeSources.isEmpty else { return .candidates([]) }

        var allCandidates: [MatchCandidate] = []
        var firstError: Error?

        for source in activeSources {
            do {
                let result = try await source.resolve(query: trimmed)
                switch result {
                case .directMatch(let candidate):
                    if let typeFilter, candidate.type != typeFilter {
                        continue
                    }
                    return .directMatch(try await hydrateIfNeeded(candidate))
                case .candidates(let items):
                    if let typeFilter {
                        allCandidates.append(contentsOf: items.filter { $0.type == typeFilter })
                    } else {
                        allCandidates.append(contentsOf: items)
                    }
                }
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }

        if allCandidates.isEmpty, let firstError {
            throw firstError
        }
        return .candidates(allCandidates)
    }

    /// Calls `lookup(candidate:)` on the candidate's `matchSource` when `needsLookup` is `true`.
    public func hydrateIfNeeded(_ candidate: MatchCandidate) async throws -> MatchCandidate {
        guard candidate.needsLookup else { return candidate }
        guard let source = sources.first(where: { $0.id == candidate.matchSource }) else {
            return candidate
        }
        return try await source.lookup(candidate: candidate) ?? candidate
    }

    /// Hydrates a chosen candidate and fetches its summary and genres. A failure to fetch only those two
    /// does not stop the item from being added; the backfill tries again later.
    public func prepareForAdding(_ candidate: MatchCandidate) async throws -> MatchCandidate {
        var ready = try await hydrateIfNeeded(candidate)
        ready.summary = ready.summary ?? candidate.summary
        if ready.genres.isEmpty { ready.genres = candidate.genres }
        // A candidate that was just hydrated already has everything its source holds.
        if !candidate.needsLookup,
           MetadataBackfill.isIncomplete(type: ready.type, summary: ready.summary, genres: ready.genres),
           let details = try? await details(type: ready.type, ids: ready.ids) {
            ready.summary = ready.summary ?? details.summary
            if ready.genres.isEmpty { ready.genres = details.genres }
        }
        return ready
    }

    /// Summary and genres from the source that covers `type`.
    public func details(type: ItemType, ids: [String: String]) async throws -> MetadataDetails? {
        guard let source = sources.first(where: { $0.supportedTypes.contains(type) }) else { return nil }
        return try await source.details(type: type, ids: ids)
    }
}
