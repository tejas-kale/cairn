import Foundation
import CairnModel

/// Deduplicates and merges pieces across Clippings and Deepwell by normalized link URL (spec §8).
public enum PieceMerger {
    /// Lowercases scheme/host and trims trailing slashes from the URL path so minor variations match.
    public static func normalizeURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            var raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
            while raw.hasSuffix("/") {
                raw.removeLast()
            }
            return raw
        }

        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        return components.string ?? url.absoluteString
    }

    /// Merges two collections of pieces via `merge(_:)`.
    public static func merge(_ first: [Piece], _ second: [Piece]) -> [Piece] {
        merge(first + second)
    }

    /// Merges pieces sharing the same normalized URL, taking the earliest `finishedAt` across sources.
    /// Pieces with `sourceURL == nil` never merge.
    public static func merge(_ pieces: [Piece]) -> [Piece] {
        enum Entry {
            case unlinked(Piece)
            case group(key: String)
        }

        var entries: [Entry] = []
        var grouped: [String: [Piece]] = [:]

        for piece in pieces {
            guard let sourceURL = piece.sourceURL else {
                entries.append(.unlinked(piece))
                continue
            }
            let key = normalizeURL(sourceURL)
            if grouped[key] == nil {
                entries.append(.group(key: key))
            }
            grouped[key, default: []].append(piece)
        }

        return entries.compactMap { entry in
            switch entry {
            case .unlinked(let piece):
                return piece
            case .group(let key):
                guard let group = grouped[key], !group.isEmpty else { return nil }
                return mergeGroup(group)
            }
        }
    }

    private static func mergeGroup(_ group: [Piece]) -> Piece {
        let earliestFinish = group.compactMap(\.finishedAt).min()
        let preferred = group.first(where: { $0.origin.isDeepwell }) ?? group[0]
        var merged = preferred
        merged.finishedAt = earliestFinish
        for origin in group.flatMap(\.origins) where !merged.origins.contains(origin) {
            merged.origins.append(origin)
        }
        if merged.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let betterTitle = group.first(where: { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.title {
            merged.title = betterTitle
        }
        return merged
    }
}
