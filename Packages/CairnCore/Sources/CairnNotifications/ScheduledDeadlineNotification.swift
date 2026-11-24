import Foundation

/// A scheduled local Mac notification for an item's start-by date (spec §7, GLOSSARY.md: Deadline reminder).
public struct ScheduledDeadlineNotification: Equatable, Hashable, Sendable {
    public static let identifierPrefix = "cairn.deadline."
    public static let defaultTitle = "Time to start"

    public let identifier: String
    public let itemID: UUID
    public let title: String
    public let body: String
    public let fireDateComponents: DateComponents
    public let userInfo: [String: String]

    public init(
        itemID: UUID,
        title: String = ScheduledDeadlineNotification.defaultTitle,
        body: String,
        fireDateComponents: DateComponents
    ) {
        self.itemID = itemID
        self.identifier = Self.identifier(for: itemID)
        self.title = title
        self.body = body
        self.fireDateComponents = fireDateComponents
        self.userInfo = ["itemID": itemID.uuidString]
    }

    public static func identifier(for itemID: UUID) -> String {
        "\(identifierPrefix)\(itemID.uuidString)"
    }

    public static func itemID(fromUserInfo userInfo: [AnyHashable: Any]) -> UUID? {
        guard let raw = userInfo["itemID"] as? String else { return nil }
        return UUID(uuidString: raw)
    }
}
