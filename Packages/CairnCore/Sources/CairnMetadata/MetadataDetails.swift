import Foundation
import CairnModel

/// The summary and genres a metadata source holds for a work.
public struct MetadataDetails: Hashable, Sendable {
    public var summary: String?
    public var genres: [String]

    public init(summary: String? = nil, genres: [String] = []) {
        self.summary = summary
        self.genres = genres
    }
}

/// Decides which items lack a summary or genres and fills them without touching anything else.
public enum MetadataBackfill {
    /// Whether the item can be looked up and lacks a field its source provides.
    public static func needsBackfill(_ item: Item) -> Bool {
        canLookUp(item) && isIncomplete(type: item.type, summary: item.summary, genres: item.genres)
    }

    /// MusicBrainz has no summaries and web pages have no genres, so those are never counted as missing.
    static func isIncomplete(type: ItemType, summary: String?, genres: [String]) -> Bool {
        (type != .album && summary == nil) || (type != .course && genres.isEmpty)
    }

    /// Fills the empty fields only, so text the user wrote is never replaced.
    public static func fill(_ item: Item, with details: MetadataDetails) -> Item {
        var filled = item
        filled.summary = item.summary ?? details.summary
        if item.genres.isEmpty { filled.genres = details.genres }
        return filled
    }

    private static func canLookUp(_ item: Item) -> Bool {
        func has(_ key: String) -> Bool { item.ids[key]?.isEmpty == false }
        return switch item.type {
        case .film, .series: has("tmdb")
        case .book: has("open_library") || has("isbn13")
        case .album: has("musicbrainz")
        case .podcast: has("feed_url")
        case .course: item.link != nil
        }
    }
}

/// Cleans the summary and genre text that metadata sources return.
enum MetadataText {
    static let maximumGenres = 5

    /// Plain text from a description that may hold HTML or Open Library's Markdown source notes; nil when empty.
    static func summary(_ raw: String?) -> String? {
        guard var text = raw?.replacingOccurrences(of: "\r\n", with: "\n") else { return nil }
        func replace(_ pattern: String, with replacement: String) {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        replace(#"<br\s*/?>"#, with: "\n")
        replace(#"</(p|div|li|h[1-6])>"#, with: "\n\n")
        replace(#"</?[a-z][^>]*>"#, with: "")
        text = OpenGraphParser.decodeHTMLEntities(text)
        replace(#"\*+(?=\S)([^*\n]+?)(?<=\S)\*+"#, with: "$1")
        replace(#"\*\*"#, with: "")
        // Open Library: everything after a rule lists other editions; "([source][1])" and "[1]: url" are citations.
        replace(#"\n\s*-{4,}[\s\S]*$"#, with: "")
        replace(#"\(?\[[^\]\n]*\]\[\d+\]\)?"#, with: "")
        replace(#"(?m)^\s*\[\d+\]:.*$"#, with: "")
        replace(#"[ \t\u{00A0}]+"#, with: " ")
        replace(#" ?\n ?"#, with: "\n")
        replace(#"\n{3,}"#, with: "\n\n")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Trims, capitalises the first letter, removes repeats regardless of case, and caps the count.
    static func genres(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in raw {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let first = trimmed.first, seen.insert(trimmed.normalizedForMatching).inserted else { continue }
            result.append(first.uppercased() + trimmed.dropFirst())
            if result.count == maximumGenres { break }
        }
        return result
    }

    private static let subjectNoise = [
        "accessible book", "protected daisy", "in library", "large type", "new york times", "bestseller",
        "reading level", "open library", "staff pick", "translation", "imaginary", "fictitious", "internet archive",
        "overdrive", "literature", "award", " in fiction",
    ]
    private static let genericSubjectParts: Set<String> = ["fiction", "general", "nonfiction", "non-fiction", "juvenile fiction", "juvenile nonfiction"]

    /// Open Library subjects mix genres with places, awards and catalogue headings. Keeps short genre-like ones,
    /// taking the specific part of headings such as "Fiction, science fiction, general".
    static func genres(fromOpenLibrarySubjects subjects: [String]) -> [String] {
        // Some works label their genres, such as "genre:fantasy"; those are better than any guess.
        let labelled = subjects.filter { $0.lowercased().hasPrefix("genre:") }.map { String($0.dropFirst("genre:".count)) }
        if !labelled.isEmpty { return genres(labelled) }

        var kept: [String] = []
        for subject in subjects {
            let lower = subject.lowercased()
            guard !lower.contains(where: { ":=()".contains($0) || $0.isNumber }),
                  !subjectNoise.contains(where: lower.contains) else { continue }
            let parts = subject
                .replacingOccurrences(of: "--", with: ",")
                .replacingOccurrences(of: " / ", with: ",")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let specific = parts.first(where: { !$0.isEmpty && !genericSubjectParts.contains($0.lowercased()) }),
                  specific.count <= 30, specific.split(separator: " ").count <= 3 else { continue }
            kept.append(specific)
        }
        if kept.isEmpty, subjects.contains(where: { $0.lowercased().hasPrefix("fiction") }) {
            return ["Fiction"]
        }
        return genres(kept)
    }
}
