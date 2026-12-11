import Foundation
import UserNotifications
import CairnNotifications

/// Handles local notification delivery and click-through navigation into Cairn.
@MainActor
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    private var openItemHandler: ((UUID) -> Void)?
    private var pendingItemID: UUID?
    private var pushDeadlineHandler: ((UUID) -> Void)?
    private var pendingPushItemIDs: [UUID] = []
    private var addSessionHandler: ((UUID) -> Void)?
    private var pendingAddSessionItemIDs: [UUID] = []

    private override init() {
        super.init()
    }

    func configure(center: UNUserNotificationCenter = .current()) {
        center.delegate = self
        center.setNotificationCategories([Self.behindAlertCategory])
    }

    /// The behind alert's actions (spec-v2 §3). Add Session and Push Deadline work without bringing Cairn forward.
    static var behindAlertCategory: UNNotificationCategory {
        UNNotificationCategory(
            identifier: BehindAlertCategory.identifier,
            actions: [
                UNNotificationAction(
                    identifier: BehindAlertCategory.addSessionAction,
                    title: "Add Session",
                    options: []
                ),
                UNNotificationAction(
                    identifier: BehindAlertCategory.pushDeadlineAction,
                    title: "Push Deadline",
                    options: []
                ),
                UNNotificationAction(
                    identifier: BehindAlertCategory.openAction,
                    title: "Open",
                    options: [.foreground]
                ),
            ],
            intentIdentifiers: [],
            options: []
        )
    }

    func setPushDeadlineHandler(_ handler: @escaping (UUID) -> Void) {
        pushDeadlineHandler = handler
        let pending = pendingPushItemIDs
        pendingPushItemIDs = []
        pending.forEach(handler)
    }

    func setAddSessionHandler(_ handler: @escaping (UUID) -> Void) {
        addSessionHandler = handler
        let pending = pendingAddSessionItemIDs
        pendingAddSessionItemIDs = []
        pending.forEach(handler)
    }

    private func handleAddSession(_ itemID: UUID) {
        if let addSessionHandler {
            addSessionHandler(itemID)
        } else {
            pendingAddSessionItemIDs.append(itemID)
        }
    }

    private func handlePushDeadline(_ itemID: UUID) {
        if let pushDeadlineHandler {
            pushDeadlineHandler(itemID)
        } else {
            pendingPushItemIDs.append(itemID)
        }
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
        let itemID = ScheduledNotification.itemID(
            fromUserInfo: response.notification.request.content.userInfo
        )
        let action = response.actionIdentifier
        Task { @MainActor in
            if let itemID {
                switch action {
                case BehindAlertCategory.pushDeadlineAction:
                    self.handlePushDeadline(itemID)
                case BehindAlertCategory.addSessionAction:
                    self.handleAddSession(itemID)
                case UNNotificationDismissActionIdentifier:
                    break
                default:
                    // The banner itself, or Open.
                    self.handleOpenItem(itemID)
                }
            }
            completionHandler()
        }
    }
}
