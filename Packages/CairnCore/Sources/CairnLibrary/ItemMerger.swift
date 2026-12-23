import Foundation
import CairnModel

/// One version of an item file in an iCloud conflict, with the time it was last written.
public struct ItemVersion: Equatable, Sendable {
    public var document: ItemDocument
    public var modificationDate: Date

    public init(document: ItemDocument, modificationDate: Date) {
        self.document = document
        self.modificationDate = modificationDate
    }
}

/// Merges conflicting versions of one item without asking the owner (spec-v2 §7).
public enum ItemMerger {
    /// Starts from the newest version and folds the older ones into it.
    public static func merge(_ versions: [ItemVersion]) -> ItemDocument {
        let newestFirst = versions.sorted { $0.modificationDate > $1.modificationDate }
        guard var result = newestFirst.first?.document else {
            preconditionFailure("ItemMerger.merge needs at least one version")
        }
        for older in newestFirst.dropFirst() {
            result.item = fold(older.document.item, into: result.item)
            if result.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.body = older.document.body
            }
        }
        return result
    }

    /// Field by field: a value set on only one side is kept, the newer value wins when both set different
    /// values, lists are combined, and progress takes the further position.
    private static func fold(_ older: Item, into newer: Item) -> Item {
        var merged = newer
        merged.creator = newer.creator ?? older.creator
        merged.year = newer.year ?? older.year
        merged.length = newer.length ?? older.length
        merged.boundedRun = newer.boundedRun ?? older.boundedRun
        merged.seasonEpisodeCounts = newer.seasonEpisodeCounts.isEmpty ? older.seasonEpisodeCounts : newer.seasonEpisodeCounts
        merged.refreshed = newer.refreshed ?? older.refreshed
        merged.reasonAdded = newer.reasonAdded ?? older.reasonAdded
        merged.link = newer.link ?? older.link
        merged.deadline = newer.deadline ?? older.deadline
        merged.rating = newer.rating ?? older.rating
        merged.ids = newer.ids.merging(older.ids) { newerValue, _ in newerValue }
        merged.tags = union(newer.tags, older.tags)
        merged.summary = newer.summary ?? older.summary
        // Not a union: a genre removed by hand on one device must not come back from the other.
        merged.genres = newer.genres.isEmpty ? older.genres : newer.genres
        merged.extraFrontmatter = union(newer.extraFrontmatter, older.extraFrontmatter)

        for idx in older.attempts.indices {
            if idx < merged.attempts.count {
                merged.attempts[idx] = fold(older.attempts[idx], into: merged.attempts[idx])
            } else {
                merged.attempts.append(older.attempts[idx])
            }
        }
        if merged.queued, merged.openAttemptIndex != nil {
            merged.queued = false
        }
        return merged
    }

    private static func fold(_ older: Attempt, into newer: Attempt) -> Attempt {
        var merged = newer
        if newer.start == .unknown { merged.start = older.start }
        if newer.outcome == nil, let outcome = older.outcome {
            merged.outcome = outcome
            merged.end = older.end
            merged.paused = false
        }
        merged.format = newer.format ?? older.format
        merged.progress = furthest(newer.progress, older.progress)
        // The latest log on either device, so a behind alert reset on one device holds on the other.
        merged.progressLogged = [newer.progressLogged, older.progressLogged].compactMap { $0 }.max()
        let seasons = Set(newer.seasons.map(\.season))
        merged.seasons = (newer.seasons + older.seasons.filter { !seasons.contains($0.season) })
            .sorted { $0.season < $1.season }
        // Episode entries from both sides, less any entry the other side deleted.
        let deleted = Set(newer.deletedEpisodes + older.deletedEpisodes)
        let kept = Set(newer.episodes.filter { !older.deletedEpisodes.contains($0) })
            .union(older.episodes.filter { !newer.deletedEpisodes.contains($0) })
        merged.episodes = kept.sorted(by: EpisodeEntry.fileOrder)
        merged.deletedEpisodes = deleted.subtracting(kept).sorted(by: EpisodeEntry.fileOrder)
        // A deleted entry must not hold the position up: fall back to the highest entry left.
        if case let .seasonEpisode(season, episode)? = merged.progress,
           deleted.contains(where: { $0.season == season && $0.episode == episode }),
           !kept.contains(where: { $0.season == season && $0.episode == episode }),
           let highest = kept.max(by: { ($0.season, $0.episode) < ($1.season, $1.episode) }) {
            merged.progress = .seasonEpisode(season: highest.season, episode: highest.episode)
        }
        return merged
    }

    private static func union(_ newer: [String], _ older: [String]) -> [String] {
        newer + older.filter { !newer.contains($0) }
    }

    /// The further of two progress values in the same unit; the newer value when units differ.
    private static func furthest(_ newer: AttemptProgress?, _ older: AttemptProgress?) -> AttemptProgress? {
        guard let newer else { return older }
        guard let older else { return newer }
        switch (newer, older) {
        case let (.page(a), .page(b)): return .page(max(a, b))
        case let (.percent(a), .percent(b)): return .percent(max(a, b))
        case let (.minutes(a), .minutes(b)): return .minutes(max(a, b))
        case let (.episodes(a), .episodes(b)): return .episodes(max(a, b))
        case let (.lessons(a), .lessons(b)): return .lessons(max(a, b))
        case let (.seasonEpisode(s1, e1), .seasonEpisode(s2, e2)):
            return (s1, e1) >= (s2, e2) ? newer : older
        default:
            return newer
        }
    }
}
