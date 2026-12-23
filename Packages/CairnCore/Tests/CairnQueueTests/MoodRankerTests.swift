import XCTest
import CairnModel
@testable import CairnQueue

final class MoodRankerTests: XCTestCase {
    private func queued(_ title: String, _ type: ItemType = .film, summary: String? = nil, genres: [String] = []) -> Item {
        Item(type: type, title: title, summary: summary, genres: genres, queued: true)
    }

    private func paused(_ title: String, _ type: ItemType = .book) throws -> Item {
        var item = Item(type: type, title: title)
        try item.startAttempt()
        try item.pause()
        return item
    }

    func testPoolHoldsQueuedAndPausedItemsOnlyInQueueOrder() throws {
        let a = queued("A"), b = queued("B"), book = queued("Book", .book)
        let resting = try paused("Resting")
        var reading = Item(type: .book, title: "Reading")
        try reading.startAttempt()
        var done = Item(type: .film, title: "Done")
        try done.recordFinishedAttempt(on: .unknown)
        let items = [a, b, book, resting, reading, done]
        let order = [b.id, book.id, a.id]

        XCTAssertEqual(MoodRanker.pool(from: items, queueOrder: order).map(\.title), ["Resting", "B", "Book", "A"])
        XCTAssertEqual(MoodRanker.pool(from: items, queueOrder: order, type: .film).map(\.title), ["B", "A"])
        XCTAssertEqual(MoodRanker.pool(from: items, queueOrder: order, excluding: [b.id, resting.id]).map(\.title), ["Book", "A"])
    }

    func testWordsInGenresCountMoreThanWordsInTheSummary() {
        let pool = [
            queued("Neither"),
            queued("In summary", summary: "A mystery on a train."),
            queued("In genres", genres: ["Mystery"]),
        ]
        XCTAssertEqual(MoodRanker.rank(pool, mood: "I want a mystery").map(\.title), ["In genres", "In summary", "Neither"])
    }

    func testMoodWordsPointAtGenres() {
        let pool = [
            queued("War", genres: ["War"]),
            queued("Comfort", genres: ["Comedy", "Family"]),
        ]
        XCTAssertEqual(MoodRanker.rank(pool, mood: "Tired, comforting").first?.title, "Comfort")
    }

    func testSciFiSpellingsMatch() {
        let pool = [queued("Drama", genres: ["Drama"]), queued("Andor", genres: ["Sci-Fi & Fantasy"]), queued("Arrival", genres: ["Science Fiction"])]
        XCTAssertEqual(MoodRanker.rank(pool, mood: "gripping scifi").map(\.title), ["Andor", "Arrival", "Drama"])
    }

    func testLargeQueueIsCutToTwentyFiveAndKeepsQueueOrderWithoutAMatch() {
        var pool = (1...200).map { queued("Film \($0)") }
        pool.append(queued("Last", genres: ["Horror"]))
        let ranked = MoodRanker.rank(pool, mood: "horror")
        XCTAssertEqual(ranked.count, 25)
        XCTAssertEqual(ranked.prefix(3).map(\.title), ["Last", "Film 1", "Film 2"])
    }

    func testPromptListsNumberedCandidatesWithShortenedSummaries() {
        let item = Item(
            type: .film, title: "Heat", creator: "Michael Mann",
            summary: String(repeating: "word ", count: 200), genres: ["Crime"], queued: true
        )
        let prompt = MoodRanker.prompt(mood: "tense", candidates: [item, queued("Bare")])
        XCTAssertTrue(prompt.contains("1. Heat by Michael Mann (Film; Crime): word"))
        XCTAssertTrue(prompt.contains("2. Bare (Film)"))
        XCTAssertTrue(prompt.contains("tense"))
        XCTAssertLessThan(prompt.count, 500)
    }

    func testPicksIgnoreUnknownAndRepeatedNumbersAndAreToppedUpFromTheRanking() {
        let candidates = [queued("A", genres: ["Drama"]), queued("B"), queued("C"), queued("D")]
        let picks = MoodRanker.picks(
            from: [(number: 3, reason: " Calm. "), (number: 3, reason: "Again"), (number: 99, reason: "None")],
            candidates: candidates
        )
        XCTAssertEqual(picks.map(\.itemID), [candidates[2].id, candidates[0].id, candidates[1].id])
        XCTAssertEqual(picks[0].reason, "Calm.")
        XCTAssertEqual(picks[1].reason, "Drama, from your queue.")
        XCTAssertEqual(picks[2].reason, "Next in your queue.")
    }

    func testASmallPoolGivesFewerPicks() {
        XCTAssertEqual(MoodRanker.picks(from: [], candidates: [queued("Only")]).count, 1)
        XCTAssertEqual(MoodRanker.picks(from: [], candidates: []).count, 0)
    }

    func testPromptStaysWithinItsBudgetHoweverLongTheFieldsAre() {
        let long = String(repeating: "語", count: 5_000)
        let pool = (1...25).map { _ in
            Item(type: .book, title: long, creator: long, summary: long, genres: [long, long, long], queued: true)
        }
        let prompt = MoodRanker.prompt(mood: long, candidates: pool)
        XCTAssertLessThanOrEqual(prompt.utf8.count, 7_500)
        XCTAssertTrue(prompt.contains("\n1. "))
        XCTAssertTrue(prompt.contains("\n3. "))
    }
}
