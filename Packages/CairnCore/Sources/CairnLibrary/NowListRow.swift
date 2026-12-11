import Foundation
import CairnModel

/// One in-progress or paused item as the Now list shows it: type, format and progress.
public struct NowListRow: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var type: ItemType
    public var formatName: String?
    public var progressText: String?
    /// Share of the item finished, from 0 to 1, when progress and length use the same unit.
    public var fractionComplete: Double?

    public var typeName: String { type.displayName }

    /// Type, format and progress joined the way the iPhone Now row reads, such as "Book · Paper · Page 312".
    public var detail: String {
        var parts = [typeName]
        if let formatName, !formatName.isEmpty { parts.append(formatName) }
        if let progressText, !progressText.isEmpty { parts.append(progressText) }
        return parts.joined(separator: " · ")
    }

    public init(stored: StoredItem) {
        let item = stored.item
        id = stored.id
        title = item.title
        type = item.type
        formatName = item.openAttempt?.format?.displayName
        progressText = item.openAttempt?.progress?.displayString
        fractionComplete = Self.fraction(progress: item.openAttempt?.progress, length: item.length)
    }

    private static func fraction(progress: AttemptProgress?, length: ItemLength?) -> Double? {
        guard let progress else { return nil }
        switch progress {
        case .percent(let percent):
            return clamp(percent / 100)
        case .page(let page):
            guard let length, length.unit == .pages, length.value > 0 else { return nil }
            return clamp(Double(page) / Double(length.value))
        case .minutes(let minutes):
            guard let length, length.unit == .minutes, length.value > 0 else { return nil }
            return clamp(Double(minutes) / Double(length.value))
        case .episodes(let episodes):
            guard let length, length.unit == .episodes, length.value > 0 else { return nil }
            return clamp(Double(episodes) / Double(length.value))
        case .lessons(let lessons):
            guard let length, length.unit == .lessons, length.value > 0 else { return nil }
            return clamp(Double(lessons) / Double(length.value))
        case .seasonEpisode:
            return nil
        }
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

extension LibrarySnapshot {
    /// In-progress items in Now-list order, with type, format and progress.
    public var inProgressRows: [NowListRow] {
        nowItems.filter { $0.item.status == .inProgress }.map { NowListRow(stored: $0) }
    }

    /// Paused items in Now-list order, with type, format and progress.
    public var pausedRows: [NowListRow] {
        nowItems.filter { $0.item.status == .paused }.map { NowListRow(stored: $0) }
    }
}
