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

    /// Whether this item type tracks numeric/episode progress on attempts (spec §3).
    public var supportsProgress: Bool {
        switch self {
        case .book, .series, .podcast, .course: true
        case .film, .album: false
        }
    }

    /// Whether this item type supports the `boundedRun` flag (spec §3).
    public var supportsBoundedRun: Bool {
        self == .series || self == .podcast
    }

    /// Whether `progress` uses a valid unit for this item type.
    public func supports(progress: AttemptProgress) -> Bool {
        switch (self, progress) {
        case (.book, .page), (.book, .percent), (.book, .minutes): true
        case (.series, .seasonEpisode): true
        case (.podcast, .episodes): true
        case (.course, .lessons): true
        default: false
        }
    }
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

    public func addingDays(_ days: Int, calendar: Calendar = .current) -> CalendarDate {
        let comps = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let base = calendar.date(from: comps),
              let shifted = calendar.date(byAdding: .day, value: days, to: base) else {
            return self
        }
        return CalendarDate(date: shifted, calendar: calendar)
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

    public static func day(_ date: CalendarDate) -> FuzzyDate {
        .day(year: date.year, month: date.month, day: date.day)
    }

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

    /// Name shown in the Now list, such as "Paper" or "Audiobook".
    public var displayName: String {
        switch rawValue {
        case "paper": "Paper"
        case "ebook": "Ebook"
        case "audiobook": "Audiobook"
        default: rawValue.capitalized
        }
    }
}

/// Where an attempt or rating came from (GLOSSARY.md: Origin).
public enum Origin: String, Codable, CaseIterable, Hashable, Sendable {
    case cairn
    case goodreads
    case imdb

    public var displayName: String {
        switch self {
        case .cairn: "Cairn"
        case .goodreads: "Goodreads"
        case .imdb: "IMDb"
        }
    }
}

/// How far an attempt has got, in the item type's unit (spec §3, GLOSSARY.md: Progress).
public enum AttemptProgress: Hashable, Codable, Sendable {
    case page(Int)
    case percent(Double)
    case minutes(Int)
    case seasonEpisode(season: Int, episode: Int)
    case episodes(Int)
    case lessons(Int)

    /// Progress as the Now list shows it, such as "Page 312" or "S2 E4".
    public var displayString: String {
        switch self {
        case .page(let page):
            "Page \(page)"
        case .percent(let percent):
            "\(percent.formatted(.number.precision(.fractionLength(0...1))))%"
        case .minutes(let minutes):
            "\(minutes) min"
        case let .seasonEpisode(season, episode):
            "S\(season) E\(episode)"
        case .episodes(let episodes):
            episodes == 1 ? "1 episode" : "\(episodes) episodes"
        case .lessons(let lessons):
            lessons == 1 ? "1 lesson" : "\(lessons) lessons"
        }
    }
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
    /// When progress was last logged on this attempt. Logging progress resets a behind alert (spec-v2 §3).
    public var progressLogged: Date?
    public var seasons: [SeasonFinish]
    /// Dated episode entries for a series attempt (GLOSSARY.md: Episode entry).
    public var episodes: [EpisodeEntry]
    /// Entries deleted on this attempt, kept so an iCloud conflict merge does not bring them back.
    public var deletedEpisodes: [EpisodeEntry]
    public var origin: Origin

    public init(
        start: FuzzyDate = .unknown,
        end: FuzzyDate? = nil,
        outcome: AttemptOutcome? = nil,
        paused: Bool = false,
        format: AttemptFormat? = nil,
        progress: AttemptProgress? = nil,
        progressLogged: Date? = nil,
        seasons: [SeasonFinish] = [],
        episodes: [EpisodeEntry] = [],
        deletedEpisodes: [EpisodeEntry] = [],
        origin: Origin = .cairn
    ) {
        self.start = start
        self.end = end
        self.outcome = outcome
        self.paused = paused
        self.format = format
        self.progress = progress
        self.progressLogged = progressLogged
        self.seasons = seasons
        self.episodes = episodes
        self.deletedEpisodes = deletedEpisodes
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

    /// The imported value on its own scale, such as "8/10 on IMDb"; nil for ratings made in Cairn (spec §10).
    public var originalDescription: String? {
        guard origin != .cairn else { return nil }
        return "\(value)/\(scale) on \(origin.displayName)"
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

/// Errors thrown by attempt lifecycle mutations on `Item`.
/// Why a rating could not be set (spec §10).
public enum RatingError: Error, Equatable, LocalizedError, Sendable {
    case starsOutOfRange(Int)

    public var errorDescription: String? {
        switch self {
        case .starsOutOfRange(let stars):
            "A rating must be 1 to 5 stars, not \(stars)."
        }
    }
}

public enum AttemptError: Error, Equatable, LocalizedError, Sendable {
    case attemptAlreadyOpen
    case noOpenAttempt
    case cannotFinishUnboundedRun
    case unsupportedProgressUnit(ItemType)
    case seasonFinishOnlyForSeries
    case invalidSeasonNumber
    case invalidEpisodeNumber
    case episodeBeyondSeason(season: Int, count: Int)

    public var errorDescription: String? {
        switch self {
        case .attemptAlreadyOpen:
            "This item already has an open attempt."
        case .noOpenAttempt:
            "This item does not have an open attempt."
        case .cannotFinishUnboundedRun:
            "Ongoing series and podcasts cannot be finished unless marked as a bounded run; drop the attempt instead."
        case .unsupportedProgressUnit(let type):
            "\(type.displayName) items do not support that progress unit."
        case .seasonFinishOnlyForSeries:
            "Season finishes can only be recorded for series."
        case .invalidSeasonNumber:
            "Season number must be at least 1."
        case .invalidEpisodeNumber:
            "Episode number must be at least 1."
        case let .episodeBeyondSeason(season, count):
            "Season \(season) has \(count) episodes."
        }
    }
}

/// A finished attempt or finished series season used by the look-back (spec §3, GLOSSARY.md: Completion).
public struct Completion: Hashable, Codable, Sendable {
    public var date: FuzzyDate
    public var season: Int?
    public var format: AttemptFormat?
    public var origin: Origin

    public var precision: DatePrecision { date.precision }

    public init(
        date: FuzzyDate,
        season: Int? = nil,
        format: AttemptFormat? = nil,
        origin: Origin = .cairn
    ) {
        self.date = date
        self.season = season
        self.format = format
        self.origin = origin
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
    /// Episodes in each season of a matched series, read from TMDB; empty for hand-entered series.
    public var seasonEpisodeCounts: [Int: Int]
    public var refreshed: CalendarDate?
    public var added: CalendarDate
    public var reasonAdded: String?
    public var tags: [String]
    /// What the work is about, from its metadata source or written by hand.
    public var summary: String?
    public var genres: [String]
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
        seasonEpisodeCounts: [Int: Int] = [:],
        refreshed: CalendarDate? = nil,
        added: CalendarDate = .today(),
        reasonAdded: String? = nil,
        tags: [String] = [],
        summary: String? = nil,
        genres: [String] = [],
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
        self.seasonEpisodeCounts = seasonEpisodeCounts
        self.refreshed = refreshed
        self.added = added
        self.reasonAdded = reasonAdded
        self.tags = tags
        self.summary = summary
        self.genres = genres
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

    /// Finished attempts plus each recorded series season finish (spec §3, GLOSSARY.md: Completion).
    public var completions: [Completion] {
        var result: [Completion] = []
        for attempt in attempts {
            for seasonFinish in attempt.seasons {
                result.append(Completion(
                    date: seasonFinish.end,
                    season: seasonFinish.season,
                    format: attempt.format,
                    origin: attempt.origin
                ))
            }
            if attempt.outcome == .finished {
                result.append(Completion(
                    date: attempt.end ?? .unknown,
                    season: nil,
                    format: attempt.format,
                    origin: attempt.origin
                ))
            }
        }
        return result
    }

    /// Index of the latest attempt if it is open (has no `outcome`), otherwise `nil`.
    public var openAttemptIndex: Int? {
        guard let idx = attempts.indices.last, attempts[idx].outcome == nil else {
            return nil
        }
        return idx
    }

    /// The current open attempt, if any.
    public var openAttempt: Attempt? {
        openAttemptIndex.map { attempts[$0] }
    }

    /// When progress was last logged on the open attempt, if ever.
    public var lastProgressLogged: Date? {
        openAttempt?.progressLogged
    }

    /// Whether a new attempt can be started (no open attempt currently exists).
    public var canStartNewAttempt: Bool {
        openAttemptIndex == nil
    }

    /// Whether this item is done or dropped and can be placed back into the queue (spec §3, §6).
    public var canQueueAgain: Bool {
        status == .done || status == .dropped
    }

    /// Whether this item can be marked finished (ongoing series/podcasts require `boundedRun == true`, spec §3).
    public var canFinish: Bool {
        if type.supportsBoundedRun {
            return boundedRun == true
        }
        return true
    }

    /// Rates the item on 1 to 5 whole stars from Cairn, replacing any earlier rating (spec §10).
    public mutating func rate(stars: Int) throws {
        guard (1...5).contains(stars) else {
            throw RatingError.starsOutOfRange(stars)
        }
        rating = Rating(value: stars, scale: 5, origin: .cairn)
    }

    /// Marks a done or dropped item as queued again without starting an attempt (spec §3, §6).
    public mutating func queueAgain() throws {
        guard openAttemptIndex == nil else {
            throw AttemptError.attemptAlreadyOpen
        }
        queued = true
    }

    /// Records an already-finished attempt directly (used when adding an item as "Finished on…", spec §6).
    public mutating func recordFinishedAttempt(
        on endDate: FuzzyDate,
        start: FuzzyDate = .unknown,
        format: AttemptFormat? = nil,
        origin: Origin = .cairn
    ) throws {
        guard openAttemptIndex == nil else {
            throw AttemptError.attemptAlreadyOpen
        }
        guard canFinish else {
            throw AttemptError.cannotFinishUnboundedRun
        }
        queued = false
        let resolvedFormat = type == .book ? format : nil
        attempts.append(Attempt(
            start: start,
            end: endDate,
            outcome: .finished,
            format: resolvedFormat,
            origin: origin
        ))
    }

    /// Starts a new open attempt dated `date`, clearing `queued` (spec §3).
    public mutating func startAttempt(
        on date: CalendarDate = .today(),
        format: AttemptFormat? = nil,
        origin: Origin = .cairn
    ) throws {
        guard openAttemptIndex == nil else {
            throw AttemptError.attemptAlreadyOpen
        }
        queued = false
        let resolvedFormat = type == .book ? format : nil
        attempts.append(Attempt(
            start: .day(date),
            format: resolvedFormat,
            origin: origin
        ))
    }

    /// Pauses the current open attempt (GLOSSARY.md: Paused).
    public mutating func pause() throws {
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }
        attempts[idx].paused = true
    }

    /// Resumes the current open attempt.
    public mutating func resume() throws {
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }
        attempts[idx].paused = false
    }

    /// Records progress on the current open attempt, validating the unit for this item type (spec §3).
    public mutating func logProgress(_ progress: AttemptProgress, at loggedAt: Date = Date()) throws {
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }
        guard type.supports(progress: progress) else {
            throw AttemptError.unsupportedProgressUnit(type)
        }
        attempts[idx].progress = progress
        attempts[idx].progressLogged = loggedAt
    }

    /// Records a finished season on the current open series attempt (spec §3).
    public mutating func addSeasonFinish(season: Int, on date: FuzzyDate) throws {
        guard type == .series else {
            throw AttemptError.seasonFinishOnlyForSeries
        }
        guard season >= 1 else {
            throw AttemptError.invalidSeasonNumber
        }
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }
        let finish = SeasonFinish(season: season, end: date)
        if let existing = attempts[idx].seasons.firstIndex(where: { $0.season == season }) {
            attempts[idx].seasons[existing] = finish
        } else {
            attempts[idx].seasons.append(finish)
            attempts[idx].seasons.sort { $0.season < $1.season }
        }
    }

    /// Finishes the current open attempt; rejects ongoing series and podcasts (`boundedRun != true`).
    public mutating func finish(on date: FuzzyDate) throws {
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }
        guard canFinish else {
            throw AttemptError.cannotFinishUnboundedRun
        }
        attempts[idx].outcome = .finished
        attempts[idx].end = date
        attempts[idx].paused = false
    }

    /// Drops the current open attempt, keeping the progress it reached (spec §3).
    public mutating func drop(on date: FuzzyDate) throws {
        guard let idx = openAttemptIndex else {
            throw AttemptError.noOpenAttempt
        }
        attempts[idx].outcome = .dropped
        attempts[idx].end = date
        attempts[idx].paused = false
    }

    /// Drops a queued item without an open attempt, clearing `queued` and recording a dropped attempt (spec §3, §7).
    public mutating func dropFromQueue(on date: FuzzyDate) throws {
        guard openAttemptIndex == nil else {
            throw AttemptError.attemptAlreadyOpen
        }
        queued = false
        attempts.append(Attempt(
            start: .unknown,
            end: date,
            outcome: .dropped,
            origin: .cairn
        ))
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
