import Foundation
import CairnModel

/// One suggested item and why it fits the mood.
public struct MoodPick: Identifiable, Hashable, Sendable {
    public var itemID: UUID
    public var reason: String
    public var id: UUID { itemID }

    public init(itemID: UUID, reason: String) {
        self.itemID = itemID
        self.reason = reason
    }
}

/// The local half of "Pick for me": chooses which items the on-device model sees, and checks what it returns.
/// The model's context window is about 4,096 tokens, so a long queue is cut down first.
public enum MoodRanker {
    public static let candidateLimit = 25
    public static let pickCount = 3
    private static let summaryLimit = 160

    /// Paused items, then queued items in queue order.
    public static func pool(
        from items: [Item],
        queueOrder: [UUID],
        type: ItemType? = nil,
        excluding excluded: Set<UUID> = []
    ) -> [Item] {
        let paused = items.filter { $0.status == .paused && (type == nil || $0.type == type) }
        let queued = QueueEngine.orderedItems(items, queueOrder: queueOrder, typeFilter: type, item: \.self).map(\.element)
        return (paused + queued).filter { !excluded.contains($0.id) }
    }

    /// The items that best match the mood's words, best first. Ties keep the pool's order.
    public static func rank(_ pool: [Item], mood: String, limit: Int = candidateLimit) -> [Item] {
        let words = moodWords(in: mood)
        let suggestedGenres = Set(words.flatMap { genresByMoodWord[$0] ?? [] })
        let scored = pool.enumerated().map { offset, item in
            (offset: offset, item: item, score: score(item, words: words, suggestedGenres: suggestedGenres))
        }
        return scored
            .sorted { ($1.score, $0.offset) < ($0.score, $1.offset) }
            .prefix(limit)
            .map(\.item)
    }

    /// The numbered candidate list and mood sent to the model.
    public static func prompt(mood: String, candidates: [Item]) -> String {
        let lines = candidates.enumerated().map { index, item in
            var line = "\(index + 1). \(item.title)"
            if let creator = item.creator, !creator.isEmpty { line += " by \(creator)" }
            var facts = [item.type.displayName]
            if !item.genres.isEmpty { facts.append(item.genres.prefix(3).joined(separator: ", ")) }
            if item.status == .paused { facts.append("already started") }
            line += " (\(facts.joined(separator: "; ")))"
            if let summary = item.summary {
                line += ": " + summary.replacingOccurrences(of: "\n", with: " ").prefix(summaryLimit)
            }
            return line
        }
        return "How I feel: \(mood.prefix(300))\n\nMy list:\n\(lines.joined(separator: "\n"))"
    }

    /// Turns the model's numbered answers into picks. Numbers that are not in the list or repeat are dropped,
    /// and the best-ranked remaining candidates fill the gaps.
    public static func picks(
        from answers: [(number: Int, reason: String)],
        candidates: [Item],
        count: Int = pickCount
    ) -> [MoodPick] {
        var picks: [MoodPick] = []
        var used = Set<UUID>()
        for answer in answers where candidates.indices.contains(answer.number - 1) {
            let item = candidates[answer.number - 1]
            guard picks.count < count, used.insert(item.id).inserted else { continue }
            let reason = answer.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            picks.append(MoodPick(itemID: item.id, reason: reason.isEmpty ? fallbackReason(for: item) : reason))
        }
        for item in candidates where picks.count < count && used.insert(item.id).inserted {
            picks.append(MoodPick(itemID: item.id, reason: fallbackReason(for: item)))
        }
        return picks
    }

    private static func fallbackReason(for item: Item) -> String {
        let place = item.status == .paused ? "already started" : "from your queue"
        guard !item.genres.isEmpty else {
            return item.status == .paused ? "You have already started this." : "Next in your queue."
        }
        return "\(item.genres.prefix(2).joined(separator: ", ")), \(place)."
    }

    // MARK: - Matching

    private static func score(_ item: Item, words: Set<String>, suggestedGenres: Set<String>) -> Int {
        guard !words.isEmpty else { return 0 }
        let genreWords = Set(item.genres.flatMap(tokens))
        let textWords = Set(tokens(item.title) + tokens(item.summary ?? "") + item.tags.flatMap(tokens))
        return 3 * words.intersection(genreWords).count
            + 2 * suggestedGenres.intersection(genreWords).count
            + words.intersection(textWords).count
    }

    private static func tokens(_ text: String) -> [String] {
        " \(text.normalizedForMatching) "
            .replacingOccurrences(of: " sci fi ", with: " scifi ")
            .replacingOccurrences(of: " science fiction ", with: " scifi ")
            .split(separator: " ")
            .map(String.init)
    }

    private static func moodWords(in mood: String) -> Set<String> {
        Set(tokens(mood)).subtracting(ignoredWords).filter { $0.count > 2 }
    }

    private static let ignoredWords: Set<String> = [
        "and", "the", "for", "but", "not", "with", "that", "this", "some", "something", "anything", "want", "need",
        "feel", "feeling", "like", "bit", "very", "really", "quite", "kind", "mood", "would", "have", "had", "just",
        "today", "tonight", "after", "long", "day", "little", "too", "film", "book", "series", "album", "podcast",
        "course", "watch", "read", "listen", "you", "are", "was", "about", "from", "into",
    ]

    private static let genresByMoodWord: [String: [String]] = {
        let groups: [(words: [String], genres: [String])] = [
            (["tired", "exhausted", "drained", "cosy", "cozy", "comforting", "comfort", "gentle", "calm", "relaxed",
              "relaxing", "slow", "quiet", "stressed", "anxious", "unwind"],
             ["comedy", "family", "animation", "romance", "ambient", "nature", "jazz", "classical", "folk"]),
            (["sad", "down", "low", "lonely", "gloomy", "blue"], ["comedy", "family", "music", "romance", "animation"]),
            (["happy", "fun", "funny", "cheerful", "silly", "laugh", "light", "playful"],
             ["comedy", "humor", "humour", "animation", "adventure", "pop"]),
            (["excited", "gripping", "thrilling", "tense", "energetic", "restless", "bored", "intense"],
             ["thriller", "action", "crime", "mystery", "adventure", "rock", "electronic", "suspense"]),
            (["thoughtful", "curious", "reflective", "focused", "learn", "learning", "inspired", "motivated"],
             ["documentary", "history", "science", "philosophy", "biography", "education", "drama"]),
            (["scared", "spooky", "creepy", "dark"], ["horror", "mystery", "thriller"]),
            (["romantic", "love", "loving"], ["romance"]),
            (["escape", "escapist", "dreamy", "wonder", "magical"], ["fantasy", "scifi", "adventure", "animation"]),
        ]
        var map: [String: [String]] = [:]
        for group in groups {
            for word in group.words { map[word, default: []] += group.genres }
        }
        return map
    }()
}
