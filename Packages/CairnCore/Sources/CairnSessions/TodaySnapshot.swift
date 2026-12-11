import Foundation
import CairnModel
import CairnQueue

/// Why a Today row needs attention (spec-v2 §5): the orange status line.
public struct TodayStatus: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case behind
        case willMiss
        case missedSession
    }

    public var kind: Kind
    /// "Behind: would finish 28 Dec, due 30 Dec · missed Thu 21:00" or "Missed Thu 21:00 session".
    public var text: String
}

/// The one action a row with a status line offers.
public enum TodayAction: Equatable, Sendable {
    /// Behind: Catch Up ▾ — move the missed session (if any), Add Session…, Push Deadline…, Open in Cairn.
    case catchUp(missed: Session?, pushTo: CalendarDate)
    /// Only a missed session: Move to <next free evening>. `to` is nil when Cairn could not work it out.
    case move(Session, to: Date?)
}

/// One in-progress item in the Today view.
public struct TodayRow: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var type: ItemType
    /// "Page 312 of 796", "Season 2 episode 6 of 10"…
    public var progressText: String?
    public var fractionComplete: Double?
    /// The position and +1 amount, or nil for items that do not log progress.
    public var position: ProgressPosition?
    public var status: TodayStatus?
    public var action: TodayAction?
}

/// A queued item whose start-by date is within a week, for the iPhone's Time to Start.
public struct TodayStartSoon: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var type: ItemType
    public var startBy: CalendarDate
}

/// Everything the menu bar Today view and the iPhone Today tab show, built without side effects.
public struct TodaySnapshot: Equatable, Sendable {
    /// The soonest session that has not ended, on any item.
    public var nextSession: Session?
    /// Sessions after the next one, for the iPhone's Coming Up.
    public var laterSessions: [Session]
    public var rows: [TodayRow]
    public var startSoon: [TodayStartSoon]

    public init(nextSession: Session?, laterSessions: [Session], rows: [TodayRow], startSoon: [TodayStartSoon]) {
        self.nextSession = nextSession
        self.laterSessions = laterSessions
        self.rows = rows
        self.startSoon = startSoon
    }

    /// Nothing to show yet, before the library opens.
    public static let empty = TodaySnapshot(nextSession: nil, laterSessions: [], rows: [], startSoon: [])

    /// Rows that are behind or have a missed session. Drives the menu bar dot and the iPhone badge.
    public var attentionCount: Int {
        rows.filter { $0.status != nil }.count
    }

    /// Builds the snapshot.
    ///
    /// - Parameters:
    ///   - sessions: Cairn's sessions from the calendar, past week included so missed ones are found.
    ///   - nextFreeEvenings: the next free evening for each missed session, by session ID, worked out
    ///     beforehand with `SessionPlanner.nextFreeEvening(length:ignoring:)`.
    public static func build(
        items: [Item],
        sessions: [Session],
        pace: PaceSettings,
        nextFreeEvenings: [String: Date] = [:],
        now: Date,
        calendar: Calendar = .current
    ) -> TodaySnapshot {
        let today = CalendarDate(date: now, calendar: calendar)
        let upcoming = sessions.filter { $0.end > now }.sorted { $0.start < $1.start }

        let rows = items
            .filter { $0.status == .inProgress }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map { item in
                row(for: item, sessions: sessions, pace: pace, nextFree: nextFreeEvenings, today: today, now: now, calendar: calendar)
            }

        let lastStartDay = today.addingDays(DeadlineEngine.liftWindowDays, calendar: calendar)
        let startSoon = items
            .compactMap { item -> TodayStartSoon? in
                guard item.status == .queued,
                      let startBy = DeadlineEngine.startByDate(for: item, pace: pace, calendar: calendar),
                      startBy <= lastStartDay else { return nil }
                return TodayStartSoon(id: item.id, title: item.title, type: item.type, startBy: startBy)
            }
            .sorted { ($0.startBy, $0.title) < ($1.startBy, $1.title) }

        return TodaySnapshot(
            nextSession: upcoming.first,
            laterSessions: Array(upcoming.dropFirst()),
            rows: rows,
            startSoon: startSoon
        )
    }

    private static func row(
        for item: Item,
        sessions: [Session],
        pace: PaceSettings,
        nextFree: [String: Date],
        today: CalendarDate,
        now: Date,
        calendar: Calendar
    ) -> TodayRow {
        let position = item.progressPosition(pace: pace)
        let progressText = position.map { position in
            position.total.map { "\(position.label) \(position.value) of \($0)" } ?? "\(position.label) \(position.value)"
        }
        let fraction = position.flatMap { position in
            position.total.flatMap { $0 > 0 ? min(1, Double(position.value) / Double($0)) : nil }
        }

        let missed = SessionPlanner.missedSessions(sessions, item: item, now: now, calendar: calendar).last
        let behind = DeadlineEngine.behindStatus(for: item, pace: pace, today: today, calendar: calendar)

        var status: TodayStatus?
        var action: TodayAction?
        if behind.state != .none, let deadline = item.deadline {
            let willMiss: Bool
            if case .willMiss = behind.state { willMiss = true } else { willMiss = false }
            var text = "\(willMiss ? "Will miss" : "Behind"): would finish \(DeadlineEngine.shortDateString(behind.finishDate)), "
                + "due \(DeadlineEngine.shortDateString(deadline.date))"
            if let missed {
                text += " · missed \(weekdayAndTime(missed.start, calendar: calendar))"
            }
            status = TodayStatus(kind: willMiss ? .willMiss : .behind, text: text)
            action = .catchUp(missed: missed, pushTo: behind.pushToDate)
        } else if let missed {
            status = TodayStatus(kind: .missedSession, text: "Missed \(weekdayAndTime(missed.start, calendar: calendar)) session")
            action = .move(missed, to: nextFree[missed.id])
        }

        return TodayRow(
            id: item.id,
            title: item.title,
            type: item.type,
            progressText: progressText,
            fractionComplete: fraction,
            position: position,
            status: status,
            action: action
        )
    }

    /// "Thu 21:00".
    public static func weekdayAndTime(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE HH:mm"
        return formatter.string(from: date)
    }
}
