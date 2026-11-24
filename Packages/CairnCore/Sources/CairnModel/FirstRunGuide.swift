import Foundation

/// One step of the first-run guide (spec §12.4), in the order it is shown.
public enum FirstRunStep: String, CaseIterable, Hashable, Sendable {
    case libraryReady
    case clippingsFolder
    case deepwellFolder
    case goodreadsImport
    case imdbImport

    /// The Settings section that offers this step later, or nil when there is nothing to do later.
    public var settingsSection: String? {
        switch self {
        case .libraryReady: nil
        case .clippingsFolder: "Clippings Folder"
        case .deepwellFolder: "Deepwell Library Folder"
        case .goodreadsImport, .imdbImport: "Imports & Ignored IDs"
        }
    }
}

/// Walks a fresh library through the first-run steps. Pure state; the app shows it and persists completion.
public struct FirstRunGuide: Hashable, Sendable {
    public private(set) var step: FirstRunStep?
    /// Steps left undone that Settings still offers, in guide order.
    public private(set) var skippedSteps: [FirstRunStep] = []

    public init() {
        step = FirstRunStep.allCases.first
    }

    public var isFinished: Bool { step == nil }

    /// Marks the current step done and moves to the next.
    public mutating func complete() {
        advance()
    }

    /// Leaves the current step undone and moves to the next.
    public mutating func skip() {
        if let current = step, current.settingsSection != nil {
            skippedSteps.append(current)
        }
        advance()
    }

    /// Closes the guide now; every step not yet reached counts as skipped.
    public mutating func dismiss() {
        while step != nil {
            skip()
        }
    }

    /// Whether to show the guide for a library with this config: only until it has been finished or dismissed once.
    public static func shouldShow(for config: CairnConfig) -> Bool {
        !config.firstRunCompleted
    }

    /// Records a finished or dismissed guide in `Cairn.yaml`'s config so it does not reappear. An unfinished guide records nothing.
    public func record(in config: inout CairnConfig) {
        if isFinished {
            config.firstRunCompleted = true
        }
    }

    private mutating func advance() {
        guard let current = step, let index = FirstRunStep.allCases.firstIndex(of: current) else { return }
        let next = FirstRunStep.allCases.index(after: index)
        step = next < FirstRunStep.allCases.endIndex ? FirstRunStep.allCases[next] : nil
    }
}
