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

/// The orange line and the confirming popover for an item that is behind or will miss.
public struct BehindPrompt: Equatable, Sendable {
    public var explanation: String
    public var pushTitle: String
    public var pushReason: String

    public init(explanation: String, pushTitle: String, pushReason: String) {
        self.explanation = explanation
        self.pushTitle = pushTitle
        self.pushReason = pushReason
    }
}

/// Whether an in-progress item would finish inside its slack, or after the deadline (spec-v2 §2).
public struct BehindStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// On time, or not an in-progress item with a deadline.
        case none
        /// Projected finish is after deadline − 3 days, and on or before the deadline.
        case behind(BehindPrompt)
        /// Projected finish is after the deadline itself.
        case willMiss(BehindPrompt)
    }

    public var state: State
    /// today + ⌈remaining ÷ pace⌉ days.
    public var finishDate: CalendarDate
    /// Projected finish plus 3 days' slack. Push Deadline moves the deadline here.
    public var pushToDate: CalendarDate

    public init(state: State, finishDate: CalendarDate, pushToDate: CalendarDate) {
        self.state = state
        self.finishDate = finishDate
        self.pushToDate = pushToDate
    }

    public var prompt: BehindPrompt? {
        switch state {
        case .none: nil
        case .behind(let prompt), .willMiss(let prompt): prompt
        }
    }
}

/// Pure deadline calculation, queue lifting, and missed-deadline logic (spec §7).
public enum DeadlineEngine {
    /// Built-in slack added when computing an item's start-by date (spec §7).
    public static let slackDays = 3

    /// A course pace is lessons per this many days (spec §7).
    private static let coursePaceSpanDays = 2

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
            return max(1, Int(ceil(remaining * Double(coursePaceSpanDays) / rate)))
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

    /// Projects whether `item` is behind at `pace` as of `today` (spec-v2 §2, GLOSSARY.md: Behind).
    ///
    /// Finish date is `today` + ⌈remaining ÷ pace⌉ days. That count is 0 when a known length is already
    /// finished. An unknown length still takes one day, the same fallback `daysRequired` uses, and films
    /// and albums take one day. The date to push to is the finish date plus 3 days' slack.
    /// Only an in-progress item with a deadline can be behind or will miss. Finishing on
    /// deadline − 3 days is still on time; finishing on the deadline is behind, not will miss.
    public static func behindStatus(
        for item: Item,
        pace: PaceSettings = .default,
        today: CalendarDate,
        calendar: Calendar = .current
    ) -> BehindStatus {
        let days = projectedFinishDays(for: item, pace: pace)
        let finishDate = today.addingDays(days, calendar: calendar)
        let pushToDate = finishDate.addingDays(slackDays, calendar: calendar)
        let datesOnly = BehindStatus(state: .none, finishDate: finishDate, pushToDate: pushToDate)

        guard item.status == .inProgress, let deadline = item.deadline else {
            return datesOnly
        }

        let slackEnds = deadline.date.addingDays(-slackDays, calendar: calendar)
        let willMiss = finishDate > deadline.date
        let behind = finishDate > slackEnds
        guard willMiss || behind else {
            return datesOnly
        }

        let finishText = shortDateString(finishDate)
        let deadlineText = shortDateString(deadline.date)
        let pushText = shortDateString(pushToDate)
        let lead = finishLead(for: item, pace: pace)
        let note = parentheticalNote(deadline.note)
        let slack = "\(slackDays) days' slack"
        let explanation = willMiss
            ? "\(lead)\(finishText), after your \(deadlineText) deadline\(note)."
            : "\(lead)\(finishText), inside the \(slack) before \(deadlineText)\(note)."
        let prompt = BehindPrompt(
            explanation: explanation,
            pushTitle: "Push deadline to \(pushText)?",
            pushReason: "\(lead)\(finishText). \(pushText) keeps your \(slack)."
        )
        let state: BehindStatus.State = willMiss ? .willMiss(prompt) : .behind(prompt)
        return BehindStatus(state: state, finishDate: finishDate, pushToDate: pushToDate)
    }

    /// ⌈remaining ÷ pace⌉ for the projected finish. Zero when a known length is already finished.
    private static func projectedFinishDays(for item: Item, pace: PaceSettings) -> Int {
        let required = daysRequired(for: item, pace: pace)
        switch item.type {
        case .film, .album:
            return required
        case .book, .series, .podcast, .course:
            guard paceLengthIsKnown(item), remainingLength(for: item) == 0 else {
                return required
            }
            return 0
        }
    }

    private static func paceLengthIsKnown(_ item: Item) -> Bool {
        guard let length = item.length, length.value > 0 else { return false }
        switch item.type {
        case .book: return length.unit == .pages
        case .series, .podcast: return length.unit == .episodes
        case .course: return length.unit == .lessons
        case .film, .album: return false
        }
    }

    /// "At 30 pages a day you'd finish ", or "You'd finish " for a film or album.
    private static func finishLead(for item: Item, pace: PaceSettings) -> String {
        switch item.type {
        case .book:
            let count = max(1, pace.pagesPerDay)
            let unit = count == 1 ? "page" : "pages"
            return "At \(count) \(unit) a day you'd finish "
        case .series, .podcast:
            let count = max(1, pace.episodesPerDay)
            let unit = count == 1 ? "episode" : "episodes"
            return "At \(count) \(unit) a day you'd finish "
        case .course:
            let count = max(1, pace.lessonsPerTwoDays)
            let unit = count == 1 ? "lesson" : "lessons"
            return "At \(count) \(unit) every \(coursePaceSpanDays) days you'd finish "
        case .film, .album:
            return "You'd finish "
        }
    }

    /// " (book club)" when the deadline has a note, otherwise empty.
    private static func parentheticalNote(_ note: String?) -> String {
        guard let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else {
            return ""
        }
        return " (\(note))"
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
        return base + parentheticalNote(deadline.note)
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
