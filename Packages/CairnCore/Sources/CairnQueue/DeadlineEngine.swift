import Foundation
import CairnModel

/// A queued item temporarily lifted above the queue because its start-by date is within the lift window (spec §7).
public struct LiftedQueueItem<Element: Sendable>: Sendable {
    public var element: Element
    public var rank: Int
    public var startByDate: CalendarDate
    public var reason: String

    public init(element: Element, rank: Int, startByDate: CalendarDate, reason: String) {
        self.element = element
        self.rank = rank
        self.startByDate = startByDate
        self.reason = reason
    }
}

extension LiftedQueueItem: Equatable where Element: Equatable {}
extension LiftedQueueItem: Hashable where Element: Hashable {}
extension LiftedQueueItem: Identifiable where Element: Identifiable {
    public var id: Element.ID { element.id }
}

/// Pure deadline calculation, queue lifting, and missed-deadline logic (spec §7).
public enum DeadlineEngine {
    /// Built-in slack added when computing an item's start-by date (spec §7).
    public static let slackDays = 3

    /// Number of days before `startByDate` when a queued item is lifted above the queue (spec §7).
    public static let liftWindowDays = 7

    /// Remaining work in the item's pace unit (pages, episodes, lessons), or `1` for films and albums.
    /// Returns `0` when length is unknown for types that require a length; `daysRequired` falls back to `1`.
    public static func remainingLength(for item: Item) -> Double {
        let openProgress = item.openAttempt?.progress

        switch item.type {
        case .film, .album:
            return 1

        case .book:
            guard let length = item.length, length.unit == .pages, length.value > 0 else {
                return 0
            }
            let total = Double(length.value)
            switch openProgress {
            case .page(let currentPage):
                return max(0, total - Double(currentPage))
            case .percent(let pct):
                let clampedPct = min(max(pct, 0), 100)
                return max(0, total * (1.0 - clampedPct / 100.0))
            default:
                return total
            }

        case .series, .podcast:
            guard let length = item.length, length.unit == .episodes, length.value > 0 else {
                return 0
            }
            let total = Double(length.value)
            switch openProgress {
            case .episodes(let completed):
                return max(0, total - Double(completed))
            case let .seasonEpisode(_, episode):
                // Cairn does not know how many episodes each season has, so in any season the
                // episode number is the progress it can be sure of.
                return max(0, total - Double(episode))
            default:
                return total
            }

        case .course:
            guard let length = item.length, length.unit == .lessons, length.value > 0 else {
                return 0
            }
            let total = Double(length.value)
            switch openProgress {
            case .lessons(let completed):
                return max(0, total - Double(completed))
            default:
                return total
            }
        }
    }

    /// Estimated days required to finish the remaining work at `pace` (minimum `1` day, including unknown lengths).
    public static func daysRequired(for item: Item, pace: PaceSettings = .default) -> Int {
        switch item.type {
        case .film, .album:
            return 1
        case .book:
            guard let length = item.length, length.unit == .pages, length.value > 0 else {
                return 1
            }
            let remaining = remainingLength(for: item)
            let rate = Double(max(1, pace.pagesPerDay))
            return max(1, Int(ceil(remaining / rate)))
        case .series, .podcast:
            guard let length = item.length, length.unit == .episodes, length.value > 0 else {
                return 1
            }
            let remaining = remainingLength(for: item)
            let rate = Double(max(1, pace.episodesPerDay))
            return max(1, Int(ceil(remaining / rate)))
        case .course:
            guard let length = item.length, length.unit == .lessons, length.value > 0 else {
                return 1
            }
            let remaining = remainingLength(for: item)
            let rate = Double(max(1, pace.lessonsPerTwoDays))
            return max(1, Int(ceil(remaining * 2.0 / rate)))
        }
    }

    /// Latest day to start `item` and finish by its deadline at `pace` with 3 days' slack (spec §7).
    public static func startByDate(
        for item: Item,
        pace: PaceSettings = .default,
        calendar: Calendar = .current
    ) -> CalendarDate? {
        guard let deadline = item.deadline else { return nil }
        let days = daysRequired(for: item, pace: pace)
        return deadline.date.addingDays(-(days + slackDays), calendar: calendar)
    }

    /// Returns queued items whose `startByDate` is within 7 days of `today` (and not yet past `deadline.date`),
    /// ordered by `(startByDate, globalRank)` without modifying their underlying queue rank.
    public static func liftedItems<Element: Sendable>(
        from queuedEntries: [RankedQueueItem<Element>],
        pace: PaceSettings = .default,
        today: CalendarDate,
        calendar: Calendar = .current,
        item: (Element) -> Item
    ) -> [LiftedQueueItem<Element>] {
        var result: [LiftedQueueItem<Element>] = []

        for entry in queuedEntries {
            let model = item(entry.element)
            guard model.status == .queued,
                  let deadline = model.deadline,
                  today <= deadline.date,
                  let startBy = startByDate(for: model, pace: pace, calendar: calendar) else {
                continue
            }
            let liftStartsOn = startBy.addingDays(-liftWindowDays, calendar: calendar)
            guard today >= liftStartsOn else {
                continue
            }
            let reason = liftReason(startBy: startBy, deadline: deadline)
            result.append(LiftedQueueItem(
                element: entry.element,
                rank: entry.rank,
                startByDate: startBy,
                reason: reason
            ))
        }

        result.sort { lhs, rhs in
            if lhs.startByDate != rhs.startByDate {
                return lhs.startByDate < rhs.startByDate
            }
            return lhs.rank < rhs.rank
        }
        return result
    }

    /// Convenience overload for `[RankedQueueItem<Item>]`.
    public static func liftedItems(
        from queuedEntries: [RankedQueueItem<Item>],
        pace: PaceSettings = .default,
        today: CalendarDate,
        calendar: Calendar = .current
    ) -> [LiftedQueueItem<Item>] {
        liftedItems(from: queuedEntries, pace: pace, today: today, calendar: calendar, item: { $0 })
    }

    /// Formats the lift reason string: e.g. `"start by 15 Jan to finish by 15 Feb (book club)"`.
    public static func liftReason(startBy: CalendarDate, deadline: Deadline) -> String {
        let base = "start by \(shortDateString(startBy)) to finish by \(shortDateString(deadline.date))"
        if let note = deadline.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return "\(base) (\(note))"
        }
        return base
    }

    private static let shortMonthNames = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    public static func shortDateString(_ date: CalendarDate) -> String {
        let monthIndex = min(max(1, date.month), 12) - 1
        return "\(date.day) \(shortMonthNames[monthIndex])"
    }

    /// Returns unfinished items (`queued`, `inProgress`, `paused`) whose deadline has passed (`deadline.date < today`),
    /// sorted earliest deadline first.
    public static func missedDeadlineItems<Element>(
        from elements: [Element],
        today: CalendarDate,
        item: (Element) -> Item
    ) -> [Element] {
        elements
            .filter { element in
                let model = item(element)
                guard let deadline = model.deadline, deadline.date < today else { return false }
                switch model.status {
                case .queued, .inProgress, .paused:
                    return true
                case .done, .dropped:
                    return false
                }
            }
            .sorted { lhs, rhs in
                let lItem = item(lhs)
                let rItem = item(rhs)
                if let ld = lItem.deadline?.date, let rd = rItem.deadline?.date, ld != rd {
                    return ld < rd
                }
                let cmp = lItem.title.localizedCaseInsensitiveCompare(rItem.title)
                if cmp != .orderedSame {
                    return cmp == .orderedAscending
                }
                return lItem.id.uuidString < rItem.id.uuidString
            }
    }

    /// Convenience overload for `[Item]`.
    public static func missedDeadlineItems(from items: [Item], today: CalendarDate) -> [Item] {
        missedDeadlineItems(from: items, today: today, item: { $0 })
    }

    /// Keeps an item after a missed deadline by clearing its deadline without changing status or queue rank.
    public static func keepMissedDeadline(_ item: inout Item) {
        item.deadline = nil
    }

    /// Sets a new finish-by date on an item's deadline while preserving any existing note.
    public static func updateDeadline(_ item: inout Item, to newDate: CalendarDate) {
        item.deadline = Deadline(date: newDate, note: item.deadline?.note)
    }

    /// Drops an item after a missed deadline, ending its open attempt or recording a dropped attempt,
    /// and clearing both `deadline` and `queued`.
    public static func dropMissedDeadline(_ item: inout Item, on date: CalendarDate = .today()) throws {
        if item.openAttemptIndex != nil {
            try item.drop(on: .day(date))
        } else {
            try item.dropFromQueue(on: .day(date))
        }
        item.queued = false
        item.deadline = nil
    }
}
