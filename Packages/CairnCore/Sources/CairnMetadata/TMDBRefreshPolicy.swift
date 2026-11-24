import Foundation
import CairnModel

/// Policy enforcing TMDB's 6-month metadata caching limit (spec §4 & §5).
public enum TMDBRefreshPolicy {
    /// Refetch before 6 months (~180 days) pass.
    public static let maxAgeDays = 170

    private static let utcGregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    /// Returns `true` when `item` carries a `tmdb` ID and its `refreshed` date is missing or at least `170` days old as of `asOf`.
    public static func needsRefresh(item: Item, asOf: CalendarDate = .today()) -> Bool {
        guard let tmdbID = item.ids["tmdb"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tmdbID.isEmpty else {
            return false
        }
        guard let refreshed = item.refreshed else {
            return true
        }
        guard let start = refreshed.date(calendar: utcGregorian),
              let end = asOf.date(calendar: utcGregorian),
              let days = utcGregorian.dateComponents([.day], from: start, to: end).day else {
            return true
        }
        return days >= maxAgeDays
    }
}
