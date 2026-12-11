import Foundation
import CairnModel
import CairnQueue

/// How far behind an item is, in the order alerts escalate (spec-v2 §2, §3).
public enum BehindAlertLevel: Int, Codable, Comparable, Sendable {
    case none = 0
    case behind = 1
    case willMiss = 2

    public init(_ state: BehindStatus.State) {
        switch state {
        case .none: self = .none
        case .behind: self = .behind
        case .willMiss: self = .willMiss
        }
    }

    public static func < (lhs: BehindAlertLevel, rhs: BehindAlertLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What one device has told the owner about one item. Kept per device, never in the library.
public struct BehindAlertRecord: Codable, Hashable, Sendable {
    /// The highest level already alerted, or taken as known after the owner logged progress.
    public var level: BehindAlertLevel
    /// The open attempt's progress-log time this record is based on. A newer log resets the record.
    public var progressLogged: Date?
    /// A future alert handed to the notification centre: its level and when it fires.
    public var scheduledLevel: BehindAlertLevel?
    public var scheduledFireDate: Date?

    public init(
        level: BehindAlertLevel,
        progressLogged: Date?,
        scheduledLevel: BehindAlertLevel? = nil,
        scheduledFireDate: Date? = nil
    ) {
        self.level = level
        self.progressLogged = progressLogged
        self.scheduledLevel = scheduledLevel
        self.scheduledFireDate = scheduledFireDate
    }

    /// The level the owner has heard about as of `now`, counting a scheduled alert that has fired.
    func alertedLevel(asOf now: Date) -> BehindAlertLevel {
        guard let scheduledLevel, let scheduledFireDate, scheduledFireDate <= now else { return level }
        return max(level, scheduledLevel)
    }
}

/// Per-device behind-alert state, keyed by item ID.
public struct BehindAlertState: Codable, Hashable, Sendable {
    public var records: [UUID: BehindAlertRecord]

    public init(records: [UUID: BehindAlertRecord] = [:]) {
        self.records = records
    }

    public static let empty = BehindAlertState()
}

/// Where a device keeps its behind-alert state (device preferences on the Mac and iPhone).
public protocol BehindAlertStateStore: Sendable {
    func load() -> BehindAlertState
    func save(_ state: BehindAlertState)
}

/// Keeps behind-alert state in memory, for tests and previews.
public final class InMemoryBehindAlertStateStore: BehindAlertStateStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state: BehindAlertState

    public init(_ state: BehindAlertState = .empty) {
        self.state = state
    }

    public func load() -> BehindAlertState {
        lock.withLock { state }
    }

    public func save(_ state: BehindAlertState) {
        lock.withLock { self.state = state }
    }
}

/// Keeps behind-alert state as JSON in `UserDefaults`, so each device has its own.
public final class UserDefaultsBehindAlertStateStore: BehindAlertStateStore, @unchecked Sendable {
    public static let defaultKey = "behindAlertState"

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = UserDefaultsBehindAlertStateStore.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> BehindAlertState {
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(BehindAlertState.self, from: data) else {
            return .empty
        }
        return state
    }

    public func save(_ state: BehindAlertState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key)
    }
}

/// The behind alerts to hand to the notification centre, and the state to keep if they are added.
public struct BehindAlertPlan: Equatable, Sendable {
    public var alerts: [ScheduledNotification]
    public var state: BehindAlertState

    public init(alerts: [ScheduledNotification], state: BehindAlertState) {
        self.alerts = alerts
        self.state = state
    }
}

/// Pure planner for behind alerts (spec-v2 §3, GLOSSARY.md: Behind alert).
///
/// - An item alerts when it first becomes behind, and once more if it reaches "will miss".
/// - A newer progress log resets the record. The level the item is at when the owner logs is taken as
///   known, so logging progress never sends an alert by itself; the item alerts again if it falls
///   further behind later.
/// - Besides alerting now, each item gets one future alert for the next level it would reach if no
///   more progress is logged, on that day at `alertTime`. The owner hears about the slip without
///   opening Cairn. A newer log, a new deadline or a new pace replaces it on the next reconcile.
public enum BehindAlertPlanner {
    /// Days ahead the planner looks for the next level. Past the deadline every item will miss, so this is a cap.
    static let lookaheadDays = 3_660

    public static func plan(
        items: [Item],
        pace: PaceSettings,
        state: BehindAlertState,
        alertTime: String = DeadlineReminderSettings.default.time,
        today: CalendarDate,
        now: Date,
        calendar: Calendar = .current
    ) -> BehindAlertPlan {
        let (hour, minute) = DeadlineReminderScheduler.parseTime(alertTime)
        var alerts: [ScheduledNotification] = []
        var records: [UUID: BehindAlertRecord] = [:]

        for item in items.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard item.status == .inProgress, item.deadline != nil else { continue }

            let status = DeadlineEngine.behindStatus(for: item, pace: pace, today: today, calendar: calendar)
            let current = BehindAlertLevel(status.state)
            let logged = item.lastProgressLogged
            let prior = state.records[item.id]

            let known: BehindAlertLevel
            if let prior, prior.progressLogged != logged {
                // The owner just logged progress: take the current level as known, without alerting.
                known = current
            } else {
                let alerted = prior?.alertedLevel(asOf: now) ?? .none
                if current > alerted, let prompt = status.prompt {
                    alerts.append(alert(for: item, level: current, prompt: prompt, fireDateComponents: nil))
                    known = current
                } else {
                    // Improving without a log (a pushed deadline, a faster pace) lets the item alert again later.
                    known = current == .none ? .none : alerted
                }
            }

            var record = BehindAlertRecord(level: known, progressLogged: logged)
            if let next = nextAlert(
                for: item,
                above: known,
                pace: pace,
                today: today,
                hour: hour,
                minute: minute,
                now: now,
                calendar: calendar
            ) {
                alerts.append(next.notification)
                record.scheduledLevel = next.level
                record.scheduledFireDate = next.fireDate
            }

            if record.level != .none || record.scheduledLevel != nil {
                records[item.id] = record
            }
        }

        return BehindAlertPlan(alerts: alerts, state: BehindAlertState(records: records))
    }

    /// Title for a behind alert, as in the mockups: "Behind on <title>" or "Will miss: <title>".
    public static func title(for item: Item, level: BehindAlertLevel) -> String {
        level == .willMiss ? "Will miss: \(item.title)" : "Behind on \(item.title)"
    }

    private static func alert(
        for item: Item,
        level: BehindAlertLevel,
        prompt: BehindPrompt,
        fireDateComponents: DateComponents?
    ) -> ScheduledNotification {
        .behindAlert(
            itemID: item.id,
            level: level,
            title: title(for: item, level: level),
            body: prompt.explanation,
            fireDateComponents: fireDateComponents
        )
    }

    private struct FutureAlert {
        var level: BehindAlertLevel
        var fireDate: Date
        var notification: ScheduledNotification
    }

    /// The first day from tomorrow on which the item, with no more progress, reaches a level above `known`.
    private static func nextAlert(
        for item: Item,
        above known: BehindAlertLevel,
        pace: PaceSettings,
        today: CalendarDate,
        hour: Int,
        minute: Int,
        now: Date,
        calendar: Calendar
    ) -> FutureAlert? {
        guard known < .willMiss else { return nil }
        for offset in 1...lookaheadDays {
            let day = today.addingDays(offset, calendar: calendar)
            let status = DeadlineEngine.behindStatus(for: item, pace: pace, today: day, calendar: calendar)
            let level = BehindAlertLevel(status.state)
            guard level > known, let prompt = status.prompt else { continue }

            let components = DateComponents(year: day.year, month: day.month, day: day.day, hour: hour, minute: minute)
            guard let fireDate = calendar.date(from: components), fireDate > now else { continue }
            return FutureAlert(
                level: level,
                fireDate: fireDate,
                notification: alert(for: item, level: level, prompt: prompt, fireDateComponents: components)
            )
        }
        return nil
    }
}
