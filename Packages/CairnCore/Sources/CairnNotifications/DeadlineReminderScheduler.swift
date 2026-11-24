import Foundation
import CairnModel
import CairnQueue

/// Plans and reconciles local Mac deadline reminders on items' start-by dates (spec §7).
public actor DeadlineReminderScheduler {
    private let client: any NotificationCenterClient
    private let calendar: Calendar

    public init(
        client: any NotificationCenterClient = UserNotificationCenterClient(),
        calendar: Calendar = .current
    ) {
        self.client = client
        self.calendar = calendar
    }

    /// The most recent reconcile; each new call waits for it so overlapping calls apply in call order.
    private var lastReconcile: Task<Void, Never>?

    /// Reconciles pending `cairn.deadline.*` notifications with the current planned set.
    /// Calls run one at a time in call order, so the latest call's state always wins.
    @discardableResult
    public func reconcile(
        items: [Item],
        pace: PaceSettings = .default,
        settings: DeadlineReminderSettings = .default,
        today: CalendarDate? = nil,
        now: Date = Date()
    ) async throws -> [ScheduledDeadlineNotification] {
        let previous = lastReconcile
        let work = Task { () async throws -> [ScheduledDeadlineNotification] in
            await previous?.value
            return try await self.performReconcile(
                items: items,
                pace: pace,
                settings: settings,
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
        today: CalendarDate?,
        now: Date
    ) async throws -> [ScheduledDeadlineNotification] {
        let planned = Self.plannedNotifications(
            items: items,
            pace: pace,
            settings: settings,
            today: today,
            now: now,
            calendar: calendar
        )

        let pendingIDs = await client.pendingNotificationIdentifiers()
        let staleDeadlineIDs = pendingIDs.filter {
            $0.hasPrefix(ScheduledDeadlineNotification.identifierPrefix)
        }

        if planned.isEmpty {
            if !staleDeadlineIDs.isEmpty {
                client.removePending(identifiers: staleDeadlineIDs)
            }
            return []
        }

        let granted = try await client.requestAuthorization()
        if !staleDeadlineIDs.isEmpty {
            client.removePending(identifiers: staleDeadlineIDs)
        }
        guard granted else {
            return []
        }

        for notification in planned {
            try await client.add(notification)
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
    ) -> [ScheduledDeadlineNotification] {
        guard settings.enabled else { return [] }

        let effectiveToday = today ?? CalendarDate(date: now, calendar: calendar)
        let (hour, minute) = parseTime(settings.time)

        let candidates: [(startBy: CalendarDate, notification: ScheduledDeadlineNotification)] = items.compactMap { item in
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

            let notification = ScheduledDeadlineNotification(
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
