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
        identifier: String,
        itemID: UUID,
        title: String,
        body: String,
        fireDateComponents: DateComponents?,
        categoryIdentifier: String?
    ) {
        self.kind = kind
        self.itemID = itemID
        self.identifier = identifier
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
            identifier: identifier(for: itemID, kind: .deadlineReminder),
            itemID: itemID,
            title: title,
            body: body,
            fireDateComponents: fireDateComponents,
            categoryIdentifier: nil
        )
    }

    /// A behind alert (GLOSSARY.md: Behind alert), offering Add Session, Push Deadline and Open.
    /// Each level has its own identifier, so a "will miss" alert planned for later never replaces
    /// the "behind" alert delivered now.
    public static func behindAlert(
        itemID: UUID,
        level: BehindAlertLevel,
        title: String,
        body: String,
        fireDateComponents: DateComponents?
    ) -> ScheduledNotification {
        ScheduledNotification(
            kind: .behindAlert,
            identifier: behindIdentifier(for: itemID, level: level),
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

    /// `cairn.behind.behind.<id>` or `cairn.behind.will-miss.<id>`.
    public static func behindIdentifier(for itemID: UUID, level: BehindAlertLevel) -> String {
        let name = level == .willMiss ? "will-miss" : "behind"
        return "\(behindIdentifierPrefix)\(name).\(itemID.uuidString)"
    }

    public static func itemID(fromUserInfo userInfo: [AnyHashable: Any]) -> UUID? {
        guard let raw = userInfo["itemID"] as? String else { return nil }
        return UUID(uuidString: raw)
    }
}

/// The behind alert's actions category (spec-v2 §3).
public enum BehindAlertCategory {
    public static let identifier = "cairn.behind"
    /// Books the next free evening at the usual time and default length without bringing Cairn forward.
    public static let addSessionAction = "cairn.behind.add-session"
    /// Moves the deadline to the projected finish + 3 days without bringing Cairn forward.
    public static let pushDeadlineAction = "cairn.behind.push-deadline"
    /// Opens the item page.
    public static let openAction = "cairn.behind.open"
}
