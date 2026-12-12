import Foundation

/// Which list a site belongs to in `SiteLists`.
public enum SiteKind: String, CaseIterable, Hashable, Sendable {
    case video
    case episode
    case deepwellOnly

    /// The name Settings shows in the Kind picker.
    public var title: String {
        switch self {
        case .video: "Video"
        case .episode: "Episode"
        case .deepwellOnly: "Deepwell only"
        }
    }
}

/// One row of the Site Kinds table in Settings: a host and the list it belongs to.
public struct SiteKindRow: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var host: String
    public var kind: SiteKind

    public init(id: UUID = UUID(), host: String, kind: SiteKind) {
        self.id = id
        self.host = host
        self.kind = kind
    }

    fileprivate struct Key: Hashable {
        let host: String
        let kind: SiteKind
    }
}

extension SiteLists {
    /// The lists as table rows: video sites, then episode sites, then Deepwell-only sites.
    public var rows: [SiteKindRow] {
        video.map { SiteKindRow(host: $0, kind: .video) }
            + episode.map { SiteKindRow(host: $0, kind: .episode) }
            + deepwellOnly.map { SiteKindRow(host: $0, kind: .deepwellOnly) }
    }

    /// Builds the lists from table rows. Blank rows are left out, hosts are compared the way
    /// `SiteHost` compares them, a pasted link keeps only its host, and a host repeated in one
    /// list is kept once. A host may stay in more than one list.
    public init(rows: [SiteKindRow]) {
        var seen = Set<SiteKindRow.Key>()
        var lists = SiteLists(video: [], episode: [], deepwellOnly: [])
        for row in rows {
            guard let host = Self.normalizedHost(row.host),
                  seen.insert(SiteKindRow.Key(host: host, kind: row.kind)).inserted
            else { continue }
            switch row.kind {
            case .video: lists.video.append(host)
            case .episode: lists.episode.append(host)
            case .deepwellOnly: lists.deepwellOnly.append(host)
            }
        }
        self = lists
    }

    /// The host to store for what the owner typed, or nil when there is nothing to store.
    public static func normalizedHost(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let host = trimmed.contains("://") ? URL(string: trimmed)?.host() ?? "" : trimmed
        let normalized = SiteHost.normalize(host)
        return normalized.isEmpty ? nil : normalized
    }
}
