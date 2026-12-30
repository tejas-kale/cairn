import Foundation
import CairnModel

/// Tracks the active look-back detail selection for a year view, including toggling the undated finishes list.
public struct LookbackSelectionState: Hashable, Sendable {
    public private(set) var selection: LookbackSelection
    private var previousYearSelection: LookbackSelection?

    public init(selection: LookbackSelection = .day(.today())) {
        self.selection = selection
        self.previousYearSelection = selection == .undated ? nil : selection
    }

    public var isShowingUndated: Bool {
        selection == .undated
    }

    public var undatedToggleLabel: String {
        isShowingUndated ? "Hide them" : "Show them"
    }

    public func shouldShowUndatedBanner(undatedCount: Int) -> Bool {
        undatedCount > 0 || isShowingUndated
    }

    public mutating func select(_ newSelection: LookbackSelection) {
        if newSelection == .undated {
            if selection != .undated {
                previousYearSelection = selection
            }
        } else {
            previousYearSelection = newSelection
        }
        selection = newSelection
    }

    public mutating func resetForYear(_ defaultSelection: LookbackSelection) {
        selection = defaultSelection
        previousYearSelection = defaultSelection == .undated ? nil : defaultSelection
    }

    public mutating func toggleUndated(for yearData: LookbackYearData) {
        if isShowingUndated {
            let restored: LookbackSelection
            if let previous = previousYearSelection, previous.matchesYear(yearData.year) {
                restored = previous
            } else {
                restored = yearData.defaultSelection
            }
            selection = restored
            previousYearSelection = restored == .undated ? nil : restored
        } else {
            previousYearSelection = selection
            selection = .undated
        }
    }
}

private extension LookbackSelection {
    func matchesYear(_ year: Int) -> Bool {
        switch self {
        case .day(let date):
            date.year == year
        case .month(let selectionYear, _):
            selectionYear == year
        case .undated:
            false
        }
    }
}
