import Foundation

extension Item {
    /// Whether this item matches a free-text library search.
    ///
    /// Every whitespace-separated word in `query` must appear (case- and accent-insensitively)
    /// in at least one of: title, creator, tags, genres, summary, reason added, year, or type name.
    /// An empty query matches everything.
    public func matches(searchQuery query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return true }

        var fields: [String] = [title, type.displayName, type.pluralName]
        if let creator { fields.append(creator) }
        if let year { fields.append(String(year)) }
        if let reasonAdded { fields.append(reasonAdded) }
        fields.append(contentsOf: tags)
        fields.append(contentsOf: genres)
        if let summary { fields.append(summary) }

        return words.allSatisfy { word in
            fields.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
