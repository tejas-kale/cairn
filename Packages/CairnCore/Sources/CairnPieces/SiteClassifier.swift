import Foundation
import CairnModel

/// Classifies a piece's URL against `SiteLists` from `Cairn.yaml` (spec §8).
public struct SiteClassifier: Hashable, Sendable {
    private let videoHosts: [String]
    private let episodeHosts: [String]
    private let deepwellOnlyHosts: [String]

    public init(siteLists: SiteLists = .default) {
        self.videoHosts = Self.normalizePatterns(siteLists.video)
        self.episodeHosts = Self.normalizePatterns(siteLists.episode)
        self.deepwellOnlyHosts = Self.normalizePatterns(siteLists.deepwellOnly)
    }

    public func classify(_ url: URL?) -> PieceKind {
        guard let host = normalizedHost(from: url) else {
            return .article
        }
        if matches(host: host, against: videoHosts) {
            return .video
        }
        if matches(host: host, against: episodeHosts) {
            return .episode
        }
        return .article
    }

    public func isDeepwellOnly(_ url: URL?) -> Bool {
        guard let host = normalizedHost(from: url) else {
            return false
        }
        return matches(host: host, against: deepwellOnlyHosts)
    }

    private func normalizedHost(from url: URL?) -> String? {
        let host = Piece.normalizedSite(for: url)
        return host == Piece.noLinkSite ? nil : host
    }

    private func matches(host: String, against patterns: [String]) -> Bool {
        for pattern in patterns {
            if host == pattern || host.hasSuffix("." + pattern) {
                return true
            }
        }
        return false
    }

    private static func normalizePatterns(_ raw: [String]) -> [String] {
        raw.compactMap { entry in
            var cleaned = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while cleaned.hasPrefix(".") {
                cleaned.removeFirst()
            }
            if cleaned.hasPrefix("www.") {
                cleaned = String(cleaned.dropFirst(4))
            }
            return cleaned.isEmpty ? nil : cleaned
        }
    }
}
