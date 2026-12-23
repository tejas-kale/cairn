import CairnModel
import CairnQueue
import FoundationModels

/// Asks Apple's on-device model to choose from the locally ranked candidates. Nothing leaves the Mac.
enum MoodSuggester {
    /// Why suggestions cannot run on this Mac, or nil when they can.
    static var unavailableMessage: String? {
        guard #available(macOS 26, *) else {
            return "Mood suggestions need macOS 26 or later."
        }
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Apple Intelligence is turned off. Turn it on in System Settings to get mood suggestions."
        case .unavailable(.deviceNotEligible):
            return "This Mac doesn't support Apple Intelligence, which mood suggestions need."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still getting its model ready. Try again later."
        case .unavailable:
            return "Apple Intelligence isn't available right now."
        }
    }

    @available(macOS 26, *)
    static func picks(mood: String, candidates: [Item]) async throws -> [MoodPick] {
        let session = LanguageModelSession(instructions: """
            You help someone choose what to watch, read or listen to next from their own list. \
            Choose the items that best suit how they feel. Use only numbers from the list, each at most once. \
            For each, give one short sentence saying why it suits their mood, based only on the details given.
            """)
        let answer = try await session.respond(
            to: MoodRanker.prompt(mood: mood, candidates: candidates),
            generating: MoodAnswer.self
        ).content
        return MoodRanker.picks(
            from: answer.picks.map { (number: $0.number, reason: $0.reason) },
            candidates: candidates
        )
    }
}

@available(macOS 26, *)
@Generable
private struct MoodAnswer {
    @Guide(description: "The best items for the mood, best first", .maximumCount(3))
    var picks: [Pick]

    @Generable
    struct Pick {
        @Guide(description: "The item's number in the list")
        var number: Int
        @Guide(description: "One short sentence on why it suits the mood")
        var reason: String
    }
}
