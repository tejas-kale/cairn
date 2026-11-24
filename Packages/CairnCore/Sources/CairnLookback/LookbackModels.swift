import Foundation
import CairnModel

/// A completion belonging to an `Item`, prepared for look-back placement and display (spec §3, §9).
public struct LookbackCompletion: Identifiable, Hashable, Sendable {
    public var id: String
    public var itemID: UUID
    public var itemTitle: String
    public var itemCreator: String?
    public var itemType: ItemType
    public var itemYear: Int?
    public var ids: [String: String]
    public var rating: Rating?
    public var completion: Completion

    public var date: FuzzyDate { completion.date }
    public var precision: DatePrecision { completion.precision }
    public var season: Int? { completion.season }
    public var format: AttemptFormat? { completion.format }
    public var origin: Origin { completion.origin }

    public var isApproximate: Bool {
        precision == .month || precision == .year
    }

    public var displayTitle: String {
        season.map { "\(itemTitle) · S\($0)" } ?? itemTitle
    }

    public var approximateLabel: String? {
        switch date {
        case .month(let year, let month):
            let shortNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            guard (1...12).contains(month) else { return "\(year)" }
            return "\(shortNames[month - 1]) \(year)"
        case .year(let year):
            return "\(year)"
        case .day, .unknown:
            return nil
        }
    }

    public var placedDate: CalendarDate? {
        switch date {
        case let .day(year, month, day):
            CalendarDate(year: year, month: month, day: day)
        case let .month(year, month):
            CalendarDate(year: year, month: month, day: 1)
        case let .year(year):
            CalendarDate(year: year, month: 1, day: 1)
        case .unknown:
            nil
        }
    }

    public init(
        id: String,
        itemID: UUID,
        itemTitle: String,
        itemCreator: String? = nil,
        itemType: ItemType,
        itemYear: Int? = nil,
        ids: [String: String] = [:],
        rating: Rating? = nil,
        completion: Completion
    ) {
        self.id = id
        self.itemID = itemID
        self.itemTitle = itemTitle
        self.itemCreator = itemCreator
        self.itemType = itemType
        self.itemYear = itemYear
        self.ids = ids
        self.rating = rating
        self.completion = completion
    }
}

/// Counts of pieces by `PieceKind` for a month summary (spec §9).
public struct PieceKindSplit: Hashable, Sendable {
    public var article: Int
    public var video: Int
    public var episode: Int

    public var total: Int { article + video + episode }

    public init(article: Int = 0, video: Int = 0, episode: Int = 0) {
        self.article = article
        self.video = video
        self.episode = episode
    }

    public init(pieces: [Piece]) {
        var articles = 0
        var videos = 0
        var episodes = 0
        for piece in pieces {
            switch piece.kind {
            case .article: articles += 1
            case .video: videos += 1
            case .episode: episodes += 1
            }
        }
        self.article = articles
        self.video = videos
        self.episode = episodes
    }

    public func count(for kind: PieceKind) -> Int {
        switch kind {
        case .article: article
        case .video: video
        case .episode: episode
        }
    }

    public func fraction(for kind: PieceKind) -> Double {
        guard total > 0 else { return 0 }
        return Double(count(for: kind)) / Double(total)
    }
}

/// Piece count for one site in a month's top sites summary (spec §9).
public struct SitePieceCount: Identifiable, Hashable, Sendable {
    public var id: String { site }
    public var site: String
    public var count: Int

    public init(site: String, count: Int) {
        self.site = site
        self.count = count
    }
}

/// Which detail view is currently open below the look-back calendars (spec §9).
public enum LookbackSelection: Hashable, Sendable {
    case day(CalendarDate)
    case month(year: Int, month: Int)
    case undated
}

/// One day square in a look-back month calendar.
public struct LookbackDayData: Identifiable, Hashable, Sendable {
    public var id: CalendarDate { date }
    public var date: CalendarDate
    public var dayNumber: Int { date.day }
    public var isToday: Bool
    public var isFuture: Bool
    public var completions: [LookbackCompletion]
    public var pieces: [Piece]
    public var shadeLevel: Double

    public var hasCompletion: Bool { !completions.isEmpty }
    public var completionCount: Int { completions.count }
    public var hasPieces: Bool { !pieces.isEmpty }
    public var pieceCount: Int { pieces.count }

    public init(
        date: CalendarDate,
        isToday: Bool = false,
        isFuture: Bool = false,
        completions: [LookbackCompletion] = [],
        pieces: [Piece] = [],
        shadeLevel: Double = 0
    ) {
        self.date = date
        self.isToday = isToday
        self.isFuture = isFuture
        self.completions = completions
        self.pieces = pieces
        self.shadeLevel = shadeLevel
    }
}

/// One month calendar card in the 12-month look-back grid.
public struct LookbackMonthData: Identifiable, Hashable, Sendable {
    public enum CalendarCell: Hashable, Identifiable, Sendable {
        case empty(index: Int)
        case day(LookbackDayData)

        public var id: String {
            switch self {
            case .empty(let index): "empty-\(index)"
            case .day(let day): day.date.isoString
            }
        }
    }

    public var id: String { String(format: "%04d-%02d", year, month) }
    public var year: Int
    public var month: Int
    public var monthName: String
    public var shortMonthName: String
    public var weekdaySymbols: [String]
    public var leadingEmptyCount: Int
    public var days: [LookbackDayData]
    public var completions: [LookbackCompletion]
    public var pieces: [Piece]
    public var kindSplit: PieceKindSplit
    public var topSites: [SitePieceCount]

    public var completionCount: Int { completions.count }
    public var pieceCount: Int { pieces.count }

    public var cells: [CalendarCell] {
        (0..<leadingEmptyCount).map { CalendarCell.empty(index: $0) } + days.map { CalendarCell.day($0) }
    }

    public func day(_ dayNumber: Int) -> LookbackDayData? {
        days.first { $0.dayNumber == dayNumber }
    }

    public init(
        year: Int,
        month: Int,
        monthName: String,
        shortMonthName: String,
        weekdaySymbols: [String],
        leadingEmptyCount: Int,
        days: [LookbackDayData],
        completions: [LookbackCompletion],
        pieces: [Piece] = [],
        topSiteLimit: Int = 6
    ) {
        self.year = year
        self.month = month
        self.monthName = monthName
        self.shortMonthName = shortMonthName
        self.weekdaySymbols = weekdaySymbols
        self.leadingEmptyCount = leadingEmptyCount
        self.days = days
        self.completions = completions
        self.pieces = pieces
        self.kindSplit = PieceKindSplit(pieces: pieces)

        var countsBySite: [String: Int] = [:]
        for piece in pieces {
            countsBySite[piece.site, default: 0] += 1
        }
        self.topSites = countsBySite
            .map { SitePieceCount(site: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.site < rhs.site
            }
            .prefix(topSiteLimit)
            .map { $0 }
    }
}

/// All 12 months of look-back data for a single year, plus library-wide undated finishes.
public struct LookbackYearData: Hashable, Sendable {
    public var year: Int
    public var today: CalendarDate
    public var months: [LookbackMonthData]
    public var undatedCompletions: [LookbackCompletion]
    public var undatedPieces: [Piece]

    public var totalCompletionCount: Int {
        months.reduce(0) { $0 + $1.completionCount }
    }

    public var totalPieceCount: Int {
        months.reduce(0) { $0 + $1.pieceCount }
    }

    public var totalUndatedCount: Int {
        undatedCompletions.count + undatedPieces.count
    }

    public func month(_ monthNumber: Int) -> LookbackMonthData? {
        months.first { $0.month == monthNumber }
    }

    public func day(_ date: CalendarDate) -> LookbackDayData? {
        guard date.year == year else { return nil }
        return month(date.month)?.day(date.day)
    }

    public var defaultSelection: LookbackSelection {
        if year == today.year {
            return .day(today)
        }
        let latestDay = months
            .flatMap(\.days)
            .filter { $0.hasCompletion || $0.hasPieces }
            .map(\.date)
            .max()
        return .day(latestDay ?? CalendarDate(year: year, month: 1, day: 1))
    }

    public init(
        year: Int,
        today: CalendarDate,
        months: [LookbackMonthData],
        undatedCompletions: [LookbackCompletion],
        undatedPieces: [Piece] = []
    ) {
        self.year = year
        self.today = today
        self.months = months
        self.undatedCompletions = undatedCompletions
        self.undatedPieces = undatedPieces
    }
}

/// Filtered undated completions and pieces when viewing Undated finishes (spec §9).
public struct LookbackUndatedData: Hashable, Sendable {
    public var completions: [LookbackCompletion]
    public var pieces: [Piece]

    public var totalCount: Int {
        completions.count + pieces.count
    }

    public init(completions: [LookbackCompletion] = [], pieces: [Piece] = []) {
        self.completions = completions
        self.pieces = pieces
    }
}

/// Result of building look-back data for a `LookbackFilter` (`year` or `undated`, spec §9).
public enum LookbackFilteredData: Hashable, Sendable {
    case year(LookbackYearData)
    case undated(LookbackUndatedData)

    public var yearData: LookbackYearData? {
        if case .year(let data) = self { return data }
        return nil
    }

    public var undatedData: LookbackUndatedData? {
        if case .undated(let data) = self { return data }
        return nil
    }

    public var undatedCompletions: [LookbackCompletion] {
        switch self {
        case .year(let data): data.undatedCompletions
        case .undated(let data): data.completions
        }
    }

    public var undatedPieces: [Piece] {
        switch self {
        case .year(let data): data.undatedPieces
        case .undated(let data): data.pieces
        }
    }

    public var totalUndatedCount: Int {
        undatedCompletions.count + undatedPieces.count
    }
}

/// Pure view-model builder for the look-back calendars and completion/piece summaries (spec §9).
public enum LookbackBuilder {
    public static var defaultCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = 2 // Monday
        return calendar
    }

    public static func extractCompletions(from items: [Item]) -> [LookbackCompletion] {
        var result: [LookbackCompletion] = []
        for item in items {
            for (index, completion) in item.completions.enumerated() {
                result.append(LookbackCompletion(
                    id: "\(item.id.uuidString)-\(index)",
                    itemID: item.id,
                    itemTitle: item.title,
                    itemCreator: item.creator,
                    itemType: item.type,
                    itemYear: item.year,
                    ids: item.ids,
                    rating: item.rating,
                    completion: completion
                ))
            }
        }
        return result
    }

    public static func availableYears(
        from items: [Item],
        pieces: [Piece] = [],
        today: CalendarDate = .today()
    ) -> [Int] {
        var years: Set<Int> = [today.year]
        for completion in extractCompletions(from: items) {
            if let placed = completion.placedDate {
                years.insert(placed.year)
            }
        }
        for piece in pieces {
            if let finished = piece.finishedAt {
                years.insert(finished.year)
            }
        }
        return years.sorted(by: >)
    }

    public static func buildFiltered(
        from items: [Item],
        pieces: [Piece] = [],
        filter: LookbackFilter = LookbackFilter(),
        today: CalendarDate = .today(),
        calendar: Calendar = defaultCalendar
    ) -> LookbackFilteredData {
        switch filter.yearChoice {
        case .year(let year):
            return .year(buildYear(year, from: items, pieces: pieces, filter: filter, today: today, calendar: calendar))
        case .undated:
            let undatedCompletions = extractCompletions(from: items)
                .filter { $0.placedDate == nil && filter.matches($0) }
                .sorted(by: completionSortOrder)
            let undatedPieces = pieces
                .filter { $0.finishedAt == nil && filter.matches($0) }
                .sorted(by: pieceSortOrder)
            return .undated(LookbackUndatedData(completions: undatedCompletions, pieces: undatedPieces))
        }
    }

    public static func buildYear(
        _ year: Int,
        from items: [Item],
        pieces: [Piece] = [],
        filter: LookbackFilter = LookbackFilter(),
        today: CalendarDate = .today(),
        calendar: Calendar = defaultCalendar
    ) -> LookbackYearData {
        let allCompletions = extractCompletions(from: items).filter { filter.matches($0) }
        var completionsByDate: [CalendarDate: [LookbackCompletion]] = [:]
        var undatedCompletions: [LookbackCompletion] = []

        for completion in allCompletions {
            guard let placed = completion.placedDate else {
                undatedCompletions.append(completion)
                continue
            }
            if placed.year == year {
                completionsByDate[placed, default: []].append(completion)
            }
        }
        undatedCompletions.sort(by: completionSortOrder)

        let filteredPieces = pieces.filter { filter.matches($0) }
        var piecesByDate: [CalendarDate: [Piece]] = [:]
        var undatedPieces: [Piece] = []
        for piece in filteredPieces {
            guard let finished = piece.finishedAt else {
                undatedPieces.append(piece)
                continue
            }
            if finished.year == year {
                piecesByDate[finished, default: []].append(piece)
            }
        }
        undatedPieces.sort(by: pieceSortOrder)

        let maxDailyPieces = piecesByDate.values.map(\.count).max() ?? 0

        let weekdaySymbols = rotatedWeekdaySymbols(for: calendar)
        let monthSymbols = calendar.monthSymbols
        let shortMonthSymbols = calendar.shortMonthSymbols

        var months: [LookbackMonthData] = []
        months.reserveCapacity(12)

        for monthIndex in 1...12 {
            let firstOfMonthDate = CalendarDate(year: year, month: monthIndex, day: 1).date(calendar: calendar)
            let daysInMonth = firstOfMonthDate.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
            let firstWeekday = firstOfMonthDate.map { calendar.component(.weekday, from: $0) } ?? calendar.firstWeekday
            let leadingEmptyCount = (firstWeekday - calendar.firstWeekday + 7) % 7

            var days: [LookbackDayData] = []
            days.reserveCapacity(daysInMonth)
            var monthCompletions: [LookbackCompletion] = []
            var monthPieces: [Piece] = []

            for dayNum in 1...daysInMonth {
                let date = CalendarDate(year: year, month: monthIndex, day: dayNum)
                let dayCompletions = (completionsByDate[date] ?? []).sorted(by: completionSortOrder)
                let dayPieces = (piecesByDate[date] ?? []).sorted(by: pieceSortOrder)
                let shadeLevel = maxDailyPieces > 0
                    ? Double(dayPieces.count) / Double(maxDailyPieces)
                    : 0

                monthCompletions.append(contentsOf: dayCompletions)
                monthPieces.append(contentsOf: dayPieces)

                days.append(LookbackDayData(
                    date: date,
                    isToday: date == today,
                    isFuture: date > today,
                    completions: dayCompletions,
                    pieces: dayPieces,
                    shadeLevel: shadeLevel
                ))
            }

            let monthName = monthSymbols.indices.contains(monthIndex - 1)
                ? monthSymbols[monthIndex - 1]
                : String(monthIndex)
            let shortMonthName = shortMonthSymbols.indices.contains(monthIndex - 1)
                ? shortMonthSymbols[monthIndex - 1]
                : String(monthName.prefix(3))

            months.append(LookbackMonthData(
                year: year,
                month: monthIndex,
                monthName: monthName,
                shortMonthName: shortMonthName,
                weekdaySymbols: weekdaySymbols,
                leadingEmptyCount: leadingEmptyCount,
                days: days,
                completions: monthCompletions,
                pieces: monthPieces
            ))
        }

        return LookbackYearData(
            year: year,
            today: today,
            months: months,
            undatedCompletions: undatedCompletions,
            undatedPieces: undatedPieces
        )
    }

    private static func rotatedWeekdaySymbols(for calendar: Calendar) -> [String] {
        let base = calendar.veryShortStandaloneWeekdaySymbols
        guard base.count == 7 else {
            return ["M", "T", "W", "T", "F", "S", "S"]
        }
        let offset = max(0, min(6, calendar.firstWeekday - 1))
        return Array(base[offset...] + base[..<offset])
    }

    private static func completionSortOrder(_ lhs: LookbackCompletion, _ rhs: LookbackCompletion) -> Bool {
        if lhs.placedDate != rhs.placedDate {
            switch (lhs.placedDate, rhs.placedDate) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): break
            }
        }
        let titleOrder = lhs.itemTitle.localizedCaseInsensitiveCompare(rhs.itemTitle)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }
        if (lhs.season ?? 0) != (rhs.season ?? 0) {
            return (lhs.season ?? 0) < (rhs.season ?? 0)
        }
        return lhs.id < rhs.id
    }

    private static func pieceSortOrder(_ lhs: Piece, _ rhs: Piece) -> Bool {
        let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }
        return lhs.id < rhs.id
    }
}
