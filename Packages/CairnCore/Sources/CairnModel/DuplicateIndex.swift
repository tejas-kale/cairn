import Foundation

extension String {
    /// Text folded for comparison: no case, accents, apostrophes or punctuation, single spaces, "&" as "and".
    /// Text with no letters or digits (an album called "÷") is only trimmed and lowercased.
    public var normalizedForMatching: String {
        let folded = folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .replacingOccurrences(of: "&", with: " and ")
        .replacingOccurrences(of: "'", with: "")
        .replacingOccurrences(of: "\u{2019}", with: "")
        let words = folded.unicodeScalars
            .split { !CharacterSet.alphanumerics.contains($0) }
            .map { String(String.UnicodeScalarView($0)) }
        guard !words.isEmpty else {
            return trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return words.joined(separator: " ")
    }
}

/// Finds the library item a new item would duplicate.
///
/// Two items are the same work when they have the same type and either share an external metadata ID
/// or have the same normalised title and year. IDs are compared within a type because TMDB numbers
/// films and series separately.
public struct DuplicateIndex: Sendable {
    /// Entries in `Item.ids` that do not identify a work. Courses on one site often share a cover image.
    private static let nonIdentifyingKeys: Set<String> = ["cover_url"]

    private struct IDKey: Hashable {
        var type: ItemType
        var provider: String
        var value: String
    }

    private struct TitleKey: Hashable {
        var type: ItemType
        var title: String
    }

    private struct WorkKey: Hashable {
        var title: TitleKey
        var year: Int?
    }

    private var byExternalID: [IDKey: UUID] = [:]
    private var byWork: [WorkKey: UUID] = [:]
    private var byTitle: [TitleKey: UUID] = [:]

    public init(items: some Sequence<Item>) {
        for item in items {
            for key in Self.idKeys(for: item) where byExternalID[key] == nil {
                byExternalID[key] = item.id
            }
            let work = Self.workKey(for: item)
            if byWork[work] == nil { byWork[work] = item.id }
            if byTitle[work.title] == nil { byTitle[work.title] = item.id }
        }
    }

    /// The item already in the library that is the same work as `item`, if any.
    public func existingID(for item: Item) -> UUID? {
        for key in Self.idKeys(for: item) {
            if let id = byExternalID[key] { return id }
        }
        return byWork[Self.workKey(for: item)]
    }

    /// An item of this type with the same title in any year, for hand entry with the year left blank.
    public func sameTitleID(type: ItemType, title: String) -> UUID? {
        byTitle[TitleKey(type: type, title: title.normalizedForMatching)]
    }

    private static func idKeys(for item: Item) -> [IDKey] {
        item.ids.keys.sorted().compactMap { provider in
            guard !nonIdentifyingKeys.contains(provider), let raw = item.ids[provider] else { return nil }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return value.isEmpty ? nil : IDKey(type: item.type, provider: provider, value: value)
        }
    }

    private static func workKey(for item: Item) -> WorkKey {
        WorkKey(title: TitleKey(type: item.type, title: item.title.normalizedForMatching), year: item.year)
    }
}
