import Foundation

/// The exact position an owner types or steps for an in-progress item, in its v1 progress unit
/// (spec §3, spec-v2 §6): the field, the +1 button and the Log Progress sheet all read it.
public struct ProgressPosition: Hashable, Sendable {
    public enum Unit: Hashable, Sendable {
        case page
        case percent
        case minutes
        case seasonEpisode(season: Int)
        case episodes
        case lessons
    }

    public var unit: Unit
    /// "Page", "Season 2 episode", "Lesson"…
    public var label: String
    public var value: Int
    /// The highest position, when Cairn knows it.
    public var total: Int?
    /// What +1 adds: one day's pace for books, one episode or one lesson.
    public var plusOne: Int
    /// The Log Progress sheet's quick buttons: +10 and +a day for books, +1 for others.
    public var quickAmounts: [Int]

    /// The progress to log at `position`, kept between 0 and the total.
    public func progress(at position: Int) -> AttemptProgress {
        var clamped = max(0, position)
        if let total {
            clamped = min(clamped, total)
        }
        switch unit {
        case .page: return .page(clamped)
        case .percent: return .percent(Double(clamped))
        case .minutes: return .minutes(clamped)
        case .seasonEpisode(let season): return .seasonEpisode(season: season, episode: clamped)
        case .episodes: return .episodes(clamped)
        case .lessons: return .lessons(clamped)
        }
    }

    /// The progress after +1.
    public var plusOneProgress: AttemptProgress {
        progress(at: value + plusOne)
    }
}

extension Item {
    /// Minutes +1 adds for an audiobook, which has no pace of its own in v1.
    static let audiobookPlusOneMinutes = 30

    /// The position for the open attempt, or nil when the item has no open attempt or does not log progress.
    public func progressPosition(pace: PaceSettings) -> ProgressPosition? {
        guard let attempt = openAttempt, type.supportsProgress else { return nil }
        let progress = attempt.progress

        switch type {
        case .film, .album:
            return nil

        case .book:
            let pages = length.flatMap { $0.unit == .pages && $0.value > 0 ? $0.value : nil }
            let pagesPerDay = max(1, pace.pagesPerDay)
            switch progress {
            case .percent(let percent):
                let perDay = pages.map { max(1, Int((Double(pagesPerDay) * 100 / Double($0)).rounded(.up))) } ?? 5
                return ProgressPosition(
                    unit: .percent,
                    label: "Percent",
                    value: Int(percent.rounded()),
                    total: 100,
                    plusOne: perDay,
                    quickAmounts: [1, perDay]
                )
            case .minutes(let minutes):
                let step = Self.audiobookPlusOneMinutes
                return ProgressPosition(
                    unit: .minutes,
                    label: "Minute",
                    value: minutes,
                    total: length.flatMap { $0.unit == .minutes ? $0.value : nil },
                    plusOne: step,
                    quickAmounts: [10, step]
                )
            default:
                let page: Int
                if case .page(let current) = progress { page = current } else { page = 0 }
                return ProgressPosition(
                    unit: .page,
                    label: "Page",
                    value: page,
                    total: pages,
                    plusOne: pagesPerDay,
                    quickAmounts: [10, pagesPerDay]
                )
            }

        case .series, .podcast:
            if case let .seasonEpisode(season, episode) = progress {
                return ProgressPosition(
                    unit: .seasonEpisode(season: season),
                    label: "Season \(season) episode",
                    value: episode,
                    total: nil,
                    plusOne: 1,
                    quickAmounts: [1]
                )
            }
            let count: Int
            if case .episodes(let episodes) = progress { count = episodes } else { count = 0 }
            return ProgressPosition(
                unit: .episodes,
                label: "Episode",
                value: count,
                total: length.flatMap { $0.unit == .episodes && $0.value > 0 ? $0.value : nil },
                plusOne: 1,
                quickAmounts: [1]
            )

        case .course:
            let count: Int
            if case .lessons(let lessons) = progress { count = lessons } else { count = 0 }
            return ProgressPosition(
                unit: .lessons,
                label: "Lesson",
                value: count,
                total: length.flatMap { $0.unit == .lessons && $0.value > 0 ? $0.value : nil },
                plusOne: 1,
                quickAmounts: [1]
            )
        }
    }
}
