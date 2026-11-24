import Foundation
import UserNotifications
import CairnNotifications

/// Handles local notification delivery and click-through navigation into Cairn.
@MainActor
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    private var openItemHandler: ((UUID) -> Void)?
    private var pendingItemID: UUID?

    private override init() {
        super.init()
    }

    func configure(center: UNUserNotificationCenter = .current()) {
        center.delegate = self
    }

    func setOpenItemHandler(_ handler: @escaping (UUID) -> Void) {
        openItemHandler = handler
        if let pending = pendingItemID {
            pendingItemID = nil
            handler(pending)
        }
    }

    private func handleOpenItem(_ itemID: UUID) {
        if let openItemHandler {
            openItemHandler(itemID)
        } else {
            pendingItemID = itemID
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let itemID = ScheduledDeadlineNotification.itemID(
            fromUserInfo: response.notification.request.content.userInfo
        )
        Task { @MainActor in
            if let itemID {
                self.handleOpenItem(itemID)
            }
            completionHandler()
        }
    }
}
