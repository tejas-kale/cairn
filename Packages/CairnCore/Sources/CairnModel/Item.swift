import Foundation

/// The six media types tracked by Cairn (spec §1, GLOSSARY.md).
public enum ItemType: String, Codable, CaseIterable, Hashable, Sendable {
    case book
    case film
    case series
    case album
    case podcast
    case course

    /// Folder name under the library root (spec §4).
    public var folderName: String {
        switch self {
        case .book: "Books"
        case .film: "Films"
        case .series: "Series"
        case .album: "Albums"
        case .podcast: "Podcasts"
        case .course: "Courses"
        }
    }

    public var displayName: String {
        switch self {
        case .book: "Book"
        case .film: "Film"
        case .series: "Series"
        case .album: "Album"
        case .podcast: "Podcast"
        case .course: "Course"
        }
    }

    public var pluralName: String { folderName }
}

/// Derived status of an item (spec §3, never stored).
public enum ItemStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case queued
    case inProgress = "in progress"
    case paused
    case done
    case dropped

    public var displayName: String {
        switch self {
        case .queued: "Queued"
        case .inProgress: "In progress"
        case .paused: "Paused"
        case .done: "Done"
        case .dropped: "Dropped"
        }
    }
}

/// How precisely an attempt or completion date is known (GLOSSARY.md: Date precision).
public enum DatePrecision: String, Codable, CaseIterable, Hashable, Sendable {
    case day
    case month
    case year
    case unknown
}

/// A timezone-free calendar day (`YYYY-MM-DD`) used for `added`, `refreshed`, and `deadline.date`.
public struct CalendarDate: Hashable, Codable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else {
            return nil
        }
        self.year = y
        self.month = m
        self.day = d
    }

    public init(date: Date, calendar: Calendar = .current) {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = comps.year ?? 1970
        self.month = comps.month ?? 1
        self.day = comps.day ?? 1
    }

    public static func today(calendar: Calendar = .current) -> CalendarDate {
        CalendarDate(date: Date(), calendar: calendar)
    }

    public var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public func date(calendar: Calendar = .current) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    public static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }
}

/// A date paired with its precision (`day`, `month`, `year`, `unknown`).
public enum FuzzyDate: Hashable, Codable, Sendable {
    case day(year: Int, month: Int, day: Int)
    case month(year: Int, month: Int)
    case year(year: Int)
    case unknown

    public var precision: DatePrecision {
        switch self {
        case .day: .day
        case .month: .month
        case .year: .year
        case .unknown: .unknown
        }
    }

    public var rawString: String? {
        switch self {
        case let .day(y, m, d): String(format: "%04d-%02d-%02d", y, m, d)
        case let .month(y, m): String(format: "%04d-%02d", y, m)
        case let .year(y): String(format: "%04d", y)
        case .unknown: nil
        }
    }

    public static func parse(value: String?, precision: DatePrecision?) -> FuzzyDate? {
        if precision == .unknown || value == nil || value?.isEmpty == true {
            if precision == nil && value != nil && value?.isEmpty == false {
                // fall through to parse value
            } else {
                return .unknown
            }
        }
        guard let raw = value?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return .unknown
        }
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        switch (precision, parts.count) {
        case (.day, 3), (nil, 3):
            if let d = CalendarDate(isoString: raw) {
                return .day(year: d.year, month: d.month, day: d.day)
            }
            return nil
        case (.month, 2), (nil, 2):
            if parts[0].count == 4, parts[1].count == 2,
               let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) {
                return .month(year: y, month: m)
            }
            return nil
        case (.year, 1), (nil, 1):
            if parts[0].count == 4, let y = Int(parts[0]) {
                return .year(year: y)
            }
            return nil
        default:
            return nil
        }
    }
}

/// How an attempt ended (absent while the attempt is open).
public enum AttemptOutcome: String, Codable, CaseIterable, Hashable, Sendable {
    case finished
    case dropped
}

/// The form the user took an item in on one attempt (GLOSSARY.md: Format).
public struct AttemptFormat: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let paper = AttemptFormat(rawValue: "paper")
    public static let ebook = AttemptFormat(rawValue: "ebook")
    public static let audiobook = AttemptFormat(rawValue: "audiobook")
}

/// Where an attempt or rating came from (GLOSSARY.md: Origin).
public enum Origin: String, Codable, CaseIterable, Hashable, Sendable {
    case cairn
    case goodreads
    case imdb
}

/// How far an attempt has got, in the item type's unit (spec §3, GLOSSARY.md: Progress).
public enum AttemptProgress: Hashable, Codable, Sendable {
    case page(Int)
    case percent(Double)
    case minutes(Int)
    case seasonEpisode(season: Int, episode: Int)
    case episodes(Int)
    case lessons(Int)
}

/// A finished season recorded on a series attempt (spec §3).
public struct SeasonFinish: Hashable, Codable, Sendable {
    public var season: Int
    public var end: FuzzyDate

    public init(season: Int, end: FuzzyDate) {
        self.season = season
        self.end = end
    }
}

/// One go at an item, from starting it to finishing or dropping it (spec §3, GLOSSARY.md: Attempt).
public struct Attempt: Hashable, Codable, Sendable {
    public var start: FuzzyDate
    public var end: FuzzyDate?
    public var outcome: AttemptOutcome?
    public var paused: Bool
    public var format: AttemptFormat?
    public var progress: AttemptProgress?
    public var seasons: [SeasonFinish]
    public var origin: Origin

    public init(
        start: FuzzyDate = .unknown,
        end: FuzzyDate? = nil,
        outcome: AttemptOutcome? = nil,
        paused: Bool = false,
        format: AttemptFormat? = nil,
        progress: AttemptProgress? = nil,
        seasons: [SeasonFinish] = [],
        origin: Origin = .cairn
    ) {
        self.start = start
        self.end = end
        self.outcome = outcome
        self.paused = paused
        self.format = format
        self.progress = progress
        self.seasons = seasons
        self.origin = origin
    }
}

/// Finish-by date with an optional note (GLOSSARY.md: Deadline).
public struct Deadline: Hashable, Codable, Sendable {
    public var date: CalendarDate
    public var note: String?

    public init(date: CalendarDate, note: String? = nil) {
        self.date = date
        self.note = note
    }
}

/// User rating on an item, keeping original scale and origin (spec §10, GLOSSARY.md: Rating).
public struct Rating: Hashable, Codable, Sendable {
    public var value: Int
    public var scale: Int
    public var origin: Origin

    public init(value: Int, scale: Int = 5, origin: Origin = .cairn) {
        self.value = value
        self.scale = scale
        self.origin = origin
    }

    /// Five-star display value: 10-point IMDb scores halve rounded half-up (spec §10).
    public var fiveStarValue: Int {
        if scale == 10 {
            return (value + 1) / 2
        }
        return value
    }
}

public enum LengthUnit: String, Codable, CaseIterable, Hashable, Sendable {
    case pages
    case episodes
    case lessons
    case minutes
}

/// Total length of a work in its pace unit (spec §3).
public struct ItemLength: Hashable, Codable, Sendable {
    public var value: Int
    public var unit: LengthUnit

    public init(value: Int, unit: LengthUnit) {
        self.value = value
        self.unit = unit
    }
}

/// One work the user means to get through (GLOSSARY.md: Item).
public struct Item: Hashable, Sendable {
    public var id: UUID
    public var type: ItemType
    public var title: String
    public var creator: String?
    public var year: Int?
    public var length: ItemLength?
    public var ids: [String: String]
    public var boundedRun: Bool?
    public var refreshed: CalendarDate?
    public var added: CalendarDate
    public var reasonAdded: String?
    public var tags: [String]
    public var link: URL?
    public var queued: Bool
    public var deadline: Deadline?
    public var rating: Rating?
    public var attempts: [Attempt]
    /// Unknown top-level front-matter entries (including multi-line YAML blocks) preserved verbatim.
    public var extraFrontmatter: [String]

    public init(
        id: UUID = UUID(),
        type: ItemType,
        title: String,
        creator: String? = nil,
        year: Int? = nil,
        length: ItemLength? = nil,
        ids: [String: String] = [:],
        boundedRun: Bool? = nil,
        refreshed: CalendarDate? = nil,
        added: CalendarDate = .today(),
        reasonAdded: String? = nil,
        tags: [String] = [],
        link: URL? = nil,
        queued: Bool = false,
        deadline: Deadline? = nil,
        rating: Rating? = nil,
        attempts: [Attempt] = [],
        extraFrontmatter: [String] = []
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.creator = creator
        self.year = year
        self.length = length
        self.ids = ids
        self.boundedRun = boundedRun
        self.refreshed = refreshed
        self.added = added
        self.reasonAdded = reasonAdded
        self.tags = tags
        self.link = link
        self.queued = queued
        self.deadline = deadline
        self.rating = rating
        self.attempts = attempts
        self.extraFrontmatter = extraFrontmatter
    }

    /// Whether this item is tied to a metadata source match (GLOSSARY.md: Match).
    public var hasMatch: Bool {
        !ids.isEmpty
    }

    /// Status derived strictly from `queued` and `attempts` (spec §3).
    public var status: ItemStatus {
        if queued { return .queued }
        guard let latest = attempts.last else { return .queued }
        switch latest.outcome {
        case .none:
            return latest.paused ? .paused : .inProgress
        case .finished:
            return .done
        case .dropped:
            return .dropped
        }
    }
}

/// An item's parsed frontmatter paired with its exact Markdown notes body.
public struct ItemDocument: Hashable, Sendable {
    public var item: Item
    public var body: String

    public init(item: Item, body: String = "") {
        self.item = item
        self.body = body
    }
}
