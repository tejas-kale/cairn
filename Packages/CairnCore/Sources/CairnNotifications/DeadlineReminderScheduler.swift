import Foundation
import CairnModel
import CairnQueue

/// Plans and reconciles Cairn's local notifications: deadline reminders on items' start-by dates (spec §7)
/// and behind alerts (spec-v2 §3). Each kind keeps its own identifier namespace, so one never touches the other.
public actor DeadlineReminderScheduler {
    private let client: any NotificationCenterClient
    private let calendar: Calendar
    private let behindAlertState: any BehindAlertStateStore

    public init(
        client: any NotificationCenterClient = UserNotificationCenterClient(),
        calendar: Calendar = .current,
        behindAlertState: any BehindAlertStateStore = InMemoryBehindAlertStateStore()
    ) {
        self.client = client
        self.calendar = calendar
        self.behindAlertState = behindAlertState
    }

    /// The most recent reconcile; each new call waits for it so overlapping calls apply in call order.
    private var lastReconcile: Task<Void, Never>?

    /// Reconciles pending `cairn.deadline.*` and `cairn.behind.*` notifications with the current planned set.
    /// Calls run one at a time in call order, so the latest call's state always wins.
    ///
    /// - Parameters:
    ///   - behindAlerts: whether behind alerts are on (`Cairn.yaml`).
    ///   - deviceSends: whether this device sends Cairn's notifications (spec-v2 §3). When it does not,
    ///     nothing is planned and pending notifications of both kinds are removed.
    @discardableResult
    public func reconcile(
        items: [Item],
        pace: PaceSettings = .default,
        settings: DeadlineReminderSettings = .default,
        behindAlerts: Bool = false,
        deviceSends: Bool = true,
        today: CalendarDate? = nil,
        now: Date = Date()
    ) async throws -> [ScheduledNotification] {
        let previous = lastReconcile
        let work = Task { () async throws -> [ScheduledNotification] in
            await previous?.value
            return try await self.performReconcile(
                items: items,
                pace: pace,
                settings: settings,
                behindAlerts: behindAlerts,
                deviceSends: deviceSends,
                today: today,
                now: now
            )
        }
        lastReconcile = Task { _ = try? await work.value }
        return try await work.value
    }

    private func performReconcile(
        items: [Item],
        pace: PaceSettings,
        settings: DeadlineReminderSettings,
        behindAlerts: Bool,
        deviceSends: Bool,
        today: CalendarDate?,
        now: Date
    ) async throws -> [ScheduledNotification] {
        let effectiveToday = today ?? CalendarDate(date: now, calendar: calendar)
        let deadlinePlanned = deviceSends ? Self.plannedNotifications(
            items: items,
            pace: pace,
            settings: settings,
            today: effectiveToday,
            now: now,
            calendar: calendar
        ) : []
        let behindPlan = deviceSends && behindAlerts ? BehindAlertPlanner.plan(
            items: items,
            pace: pace,
            state: behindAlertState.load(),
            alertTime: settings.time,
            today: effectiveToday,
            now: now,
            calendar: calendar
        ) : nil
        let planned = deadlinePlanned + (behindPlan?.alerts ?? [])

        let pendingIDs = await client.pendingNotificationIdentifiers()
        let staleIDs = pendingIDs.filter {
            $0.hasPrefix(ScheduledNotification.deadlineIdentifierPrefix)
                || $0.hasPrefix(ScheduledNotification.behindIdentifierPrefix)
        }

        if planned.isEmpty {
            if !staleIDs.isEmpty {
                client.removePending(identifiers: staleIDs)
            }
            if let behindPlan {
                behindAlertState.save(behindPlan.state)
            }
            return []
        }

        let granted = try await client.requestAuthorization()
        if !staleIDs.isEmpty {
            client.removePending(identifiers: staleIDs)
        }
        guard granted else {
            // Nothing reached the owner, so the behind-alert state stays as it was.
            return []
        }

        for notification in planned {
            try await client.add(notification)
        }
        if let behindPlan {
            behindAlertState.save(behindPlan.state)
        }
        return planned
    }

    /// Pure planner returning the deadline notifications that should be pending for `items`.
    nonisolated public static func plannedNotifications(
        items: [Item],
        pace: PaceSettings = .default,
        settings: DeadlineReminderSettings = .default,
        today: CalendarDate? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ScheduledNotification] {
        guard settings.enabled else { return [] }

        let effectiveToday = today ?? CalendarDate(date: now, calendar: calendar)
        let (hour, minute) = parseTime(settings.time)

        let candidates: [(startBy: CalendarDate, notification: ScheduledNotification)] = items.compactMap { item in
            guard item.status == .queued,
                  let deadline = item.deadline,
                  let startBy = DeadlineEngine.startByDate(for: item, pace: pace, calendar: calendar),
                  startBy >= effectiveToday else {
                return nil
            }

            let components = DateComponents(
                year: startBy.year,
                month: startBy.month,
                day: startBy.day,
                hour: hour,
                minute: minute
            )

            guard let fireDate = calendar.date(from: components), fireDate > now else {
                return nil
            }

            let notification = ScheduledNotification.deadlineReminder(
                itemID: item.id,
                body: bodyText(for: item, deadline: deadline),
                fireDateComponents: components
            )
            return (startBy, notification)
        }

        return candidates
            .sorted { lhs, rhs in
                if lhs.startBy != rhs.startBy {
                    return lhs.startBy < rhs.startBy
                }
                return lhs.notification.itemID.uuidString < rhs.notification.itemID.uuidString
            }
            .map(\.notification)
    }

    nonisolated public static func parseTime(_ raw: String) -> (hour: Int, minute: Int) {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let hour = Int(parts[0]), (0...23).contains(hour),
              let minute = Int(parts[1]), (0...59).contains(minute) else {
            return (9, 0)
        }
        return (hour, minute)
    }

    nonisolated public static func formatTime(hour: Int, minute: Int) -> String {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            return "09:00"
        }
        return String(format: "%02d:%02d", hour, minute)
    }

    nonisolated public static func bodyText(for item: Item, deadline: Deadline) -> String {
        let shortDate = DeadlineEngine.shortDateString(deadline.date)
        let base = "Start \(item.title) today to finish by \(shortDate)"
        if let note = deadline.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return "\(base) (\(note))"
        }
        return base
    }
}
