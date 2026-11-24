import Foundation

/// The kind of short-form piece shown in the look-back (spec §8, GLOSSARY.md: Piece).
public enum PieceKind: String, Codable, CaseIterable, Hashable, Sendable {
    case article
    case video
    case episode

    public var displayName: String {
        switch self {
        case .article: "Article"
        case .video: "Video"
        case .episode: "Episode"
        }
    }
}

/// Where a piece was read from (spec §8).
public enum PieceOrigin: Hashable, Codable, Sendable {
    case clippings(URL)
    case deepwell(itemID: String, url: URL)

    /// The on-disk note or item file URL for this piece.
    public var fileURL: URL {
        switch self {
        case .clippings(let url): url
        case .deepwell(_, let url): url
        }
    }

    public var sourceName: String {
        switch self {
        case .clippings: "Clippings"
        case .deepwell: "Deepwell"
        }
    }

    public var isClippings: Bool {
        if case .clippings = self { return true }
        return false
    }

    public var isDeepwell: Bool {
        if case .deepwell = self { return true }
        return false
    }
}

/// A finished article, video, or podcast episode shown only in the look-back (spec §8, GLOSSARY.md: Piece).
public struct Piece: Identifiable, Hashable, Codable, Sendable {
    public static let noLinkSite = "(no link)"

    public var id: String
    public var title: String
    public var sourceURL: URL?
    public var site: String
    public var kind: PieceKind
    public var finishedAt: CalendarDate?
    /// Every source the piece was read from, preferred first. A piece in both Clippings and Deepwell keeps both.
    public var origins: [PieceOrigin]

    /// The preferred source: Deepwell when the piece is in both.
    public var origin: PieceOrigin { origins[0] }

    /// The sources' names for display, such as "Deepwell, Clippings".
    public var sourceNames: String {
        origins.map(\.sourceName).joined(separator: ", ")
    }

    public init(
        id: String,
        title: String,
        sourceURL: URL?,
        site: String? = nil,
        kind: PieceKind,
        finishedAt: CalendarDate?,
        origin: PieceOrigin
    ) {
        self.id = id
        self.title = title
        self.sourceURL = sourceURL
        self.site = site ?? Self.normalizedSite(for: sourceURL)
        self.kind = kind
        self.finishedAt = finishedAt
        self.origins = [origin]
    }

    /// Extracts a lowercased host without a leading `www.`, or `"(no link)"` when absent.
    public static func normalizedSite(for url: URL?) -> String {
        guard let rawHost = url?.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawHost.isEmpty else {
            return noLinkSite
        }
        if rawHost.hasPrefix("www.") {
            let stripped = String(rawHost.dropFirst(4))
            return stripped.isEmpty ? noLinkSite : stripped
        }
        return rawHost
    }
}
