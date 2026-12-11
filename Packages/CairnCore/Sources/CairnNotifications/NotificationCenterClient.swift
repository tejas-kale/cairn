import Foundation
import UserNotifications

/// Protocol seam over Mac user notifications so `DeadlineReminderScheduler` stays testable offline.
/// Deadline reminders and behind alerts both go through it, each in its own identifier namespace.
public protocol NotificationCenterClient: Sendable {
    func requestAuthorization() async throws -> Bool
    func pendingNotificationIdentifiers() async -> [String]
    func add(_ request: ScheduledNotification) async throws
    func removePending(identifiers: [String])
}

/// Default `UNUserNotificationCenter`-backed notification client.
public final class UserNotificationCenterClient: NotificationCenterClient, @unchecked Sendable {
    private let center: UNUserNotificationCenter

    public init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    public func requestAuthorization() async throws -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .denied:
            return false
        case .notDetermined:
            return try await center.requestAuthorization(options: [.alert, .sound])
        @unknown default:
            return try await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    public func pendingNotificationIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    public func add(_ request: ScheduledNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.sound = .default
        content.userInfo = request.userInfo
        if let category = request.categoryIdentifier {
            content.categoryIdentifier = category
        }

        // No fire date delivers straight away.
        let trigger = request.fireDateComponents.map {
            UNCalendarNotificationTrigger(dateMatching: $0, repeats: false)
        }

        let unRequest = UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: trigger
        )
        try await center.add(unRequest)
    }

    public func removePending(identifiers: [String]) {
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}
