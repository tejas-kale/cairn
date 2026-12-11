import Foundation

/// A local notification Cairn plans: a deadline reminder on an item's start-by date (spec §7),
/// or a behind alert (spec-v2 §3). Each kind keeps its own identifier namespace.
public struct ScheduledNotification: Equatable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case deadlineReminder
        case behindAlert
    }

    public static let deadlineIdentifierPrefix = "cairn.deadline."
    public static let behindIdentifierPrefix = "cairn.behind."
    public static let deadlineReminderTitle = "Time to start"

    public let kind: Kind
    public let identifier: String
    public let itemID: UUID
    public let title: String
    public let body: String
    /// When to deliver. `nil` delivers straight away.
    public let fireDateComponents: DateComponents?
    /// The actions category the notification shows, or `nil` for none.
    public let categoryIdentifier: String?
    public let userInfo: [String: String]

    private init(
        kind: Kind,
        itemID: UUID,
        title: String,
        body: String,
        fireDateComponents: DateComponents?,
        categoryIdentifier: String?
    ) {
        self.kind = kind
        self.itemID = itemID
        self.identifier = Self.identifier(for: itemID, kind: kind)
        self.title = title
        self.body = body
        self.fireDateComponents = fireDateComponents
        self.categoryIdentifier = categoryIdentifier
        self.userInfo = ["itemID": itemID.uuidString]
    }

    /// A deadline reminder (GLOSSARY.md: Deadline reminder).
    public static func deadlineReminder(
        itemID: UUID,
        title: String = deadlineReminderTitle,
        body: String,
        fireDateComponents: DateComponents
    ) -> ScheduledNotification {
        ScheduledNotification(
            kind: .deadlineReminder,
            itemID: itemID,
            title: title,
            body: body,
            fireDateComponents: fireDateComponents,
            categoryIdentifier: nil
        )
    }

    /// A behind alert (GLOSSARY.md: Behind alert), offering Push Deadline and Open.
    public static func behindAlert(
        itemID: UUID,
        title: String,
        body: String,
        fireDateComponents: DateComponents?
    ) -> ScheduledNotification {
        ScheduledNotification(
            kind: .behindAlert,
            itemID: itemID,
            title: title,
            body: body,
            fireDateComponents: fireDateComponents,
            categoryIdentifier: BehindAlertCategory.identifier
        )
    }

    public static func identifierPrefix(for kind: Kind) -> String {
        switch kind {
        case .deadlineReminder: deadlineIdentifierPrefix
        case .behindAlert: behindIdentifierPrefix
        }
    }

    public static func identifier(for itemID: UUID, kind: Kind) -> String {
        "\(identifierPrefix(for: kind))\(itemID.uuidString)"
    }

    public static func itemID(fromUserInfo userInfo: [AnyHashable: Any]) -> UUID? {
        guard let raw = userInfo["itemID"] as? String else { return nil }
        return UUID(uuidString: raw)
    }
}

/// The behind alert's actions category (spec-v2 §3). Add Session joins it with sessions (#48).
public enum BehindAlertCategory {
    public static let identifier = "cairn.behind"
    /// Moves the deadline to the projected finish + 3 days without bringing Cairn forward.
    public static let pushDeadlineAction = "cairn.behind.push-deadline"
    /// Opens the item page.
    public static let openAction = "cairn.behind.open"
}
