import Foundation
import CairnModel

/// Selected year or undated view in the look-back (spec §9).
public enum LookbackYearChoice: Hashable, Sendable {
    case year(Int)
    case undated

    public var yearValue: Int? {
        switch self {
        case .year(let year): year
        case .undated: nil
        }
    }

    public var isUndated: Bool {
        self == .undated
    }

    public var displayLabel: String {
        switch self {
        case .year(let year): String(year)
        case .undated: "Undated"
        }
    }
}

/// Active filter criteria for the look-back calendars, details, and undated finishes (spec §9).
public struct LookbackFilter: Hashable, Sendable {
    public var yearChoice: LookbackYearChoice
    public var types: Set<ItemType>
    public var showPieces: Bool
    public var query: String
    /// "Rated N+": keep only completions whose five-star rating is at least this (spec §10).
    public var minimumRating: Int?

    public init(
        yearChoice: LookbackYearChoice = .year(CalendarDate.today().year),
        types: Set<ItemType> = Set(ItemType.allCases),
        showPieces: Bool = true,
        query: String = "",
        minimumRating: Int? = nil
    ) {
        self.yearChoice = yearChoice
        self.types = types
        self.showPieces = showPieces
        self.query = query
        self.minimumRating = minimumRating
    }

    /// Label for a rating filter choice, such as "Rated 4+".
    public static func ratedLabel(_ stars: Int) -> String {
        "Rated \(stars)+"
    }

    public var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Number of active non-year filter dimensions (excludes `yearChoice`, spec §9).
    public var activeFilterCount: Int {
        var count = 0
        if types != Set(ItemType.allCases) {
            count += 1
        }
        if !showPieces {
            count += 1
        }
        if !trimmedQuery.isEmpty {
            count += 1
        }
        if minimumRating != nil {
            count += 1
        }
        return count
    }

    public var hasActiveFilters: Bool {
        activeFilterCount > 0
    }

    /// Clears all active filters while keeping `yearChoice`.
    public mutating func reset() {
        types = Set(ItemType.allCases)
        showPieces = true
        query = ""
        minimumRating = nil
    }

    public mutating func toggleType(_ type: ItemType) {
        if types.contains(type) {
            types.remove(type)
        } else {
            types.insert(type)
        }
    }

    public func matches(_ completion: LookbackCompletion) -> Bool {
        guard types.contains(completion.itemType) else { return false }
        if let minimumRating {
            guard let stars = completion.rating?.fiveStarValue, stars >= minimumRating else { return false }
        }
        let q = trimmedQuery
        guard !q.isEmpty else { return true }
        if completion.itemTitle.localizedCaseInsensitiveContains(q) {
            return true
        }
        if let creator = completion.itemCreator, creator.localizedCaseInsensitiveContains(q) {
            return true
        }
        return false
    }

    public func matches(_ piece: Piece) -> Bool {
        guard showPieces else { return false }
        guard minimumRating == nil else { return false }
        let q = trimmedQuery
        guard !q.isEmpty else { return true }
        return piece.title.localizedCaseInsensitiveContains(q)
            || piece.site.localizedCaseInsensitiveContains(q)
    }
}
