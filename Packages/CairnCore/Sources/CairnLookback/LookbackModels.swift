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

    public var hasCompletion: Bool { !completions.isEmpty }
    public var completionCount: Int { completions.count }

    public init(
        date: CalendarDate,
        isToday: Bool = false,
        isFuture: Bool = false,
        completions: [LookbackCompletion] = []
    ) {
        self.date = date
        self.isToday = isToday
        self.isFuture = isFuture
        self.completions = completions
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

    public var completionCount: Int { completions.count }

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
        completions: [LookbackCompletion]
    ) {
        self.year = year
        self.month = month
        self.monthName = monthName
        self.shortMonthName = shortMonthName
        self.weekdaySymbols = weekdaySymbols
        self.leadingEmptyCount = leadingEmptyCount
        self.days = days
        self.completions = completions
    }
}

/// All 12 months of look-back data for a single year, plus library-wide undated completions.
public struct LookbackYearData: Hashable, Sendable {
    public var year: Int
    public var today: CalendarDate
    public var months: [LookbackMonthData]
    public var undatedCompletions: [LookbackCompletion]

    public var totalCompletionCount: Int {
        months.reduce(0) { $0 + $1.completionCount }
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
            .filter(\.hasCompletion)
            .map(\.date)
            .max()
        return .day(latestDay ?? CalendarDate(year: year, month: 1, day: 1))
    }

    public init(
        year: Int,
        today: CalendarDate,
        months: [LookbackMonthData],
        undatedCompletions: [LookbackCompletion]
    ) {
        self.year = year
        self.today = today
        self.months = months
        self.undatedCompletions = undatedCompletions
    }
}

/// Pure view-model builder for the look-back calendars and completion summaries (spec §9).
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
        today: CalendarDate = .today()
    ) -> [Int] {
        var years: Set<Int> = [today.year]
        for completion in extractCompletions(from: items) {
            if let placed = completion.placedDate {
                years.insert(placed.year)
            }
        }
        return years.sorted(by: >)
    }

    public static func buildYear(
        _ year: Int,
        from items: [Item],
        today: CalendarDate = .today(),
        calendar: Calendar = defaultCalendar
    ) -> LookbackYearData {
        let allCompletions = extractCompletions(from: items)
        var completionsByDate: [CalendarDate: [LookbackCompletion]] = [:]
        var undated: [LookbackCompletion] = []

        for completion in allCompletions {
            guard let placed = completion.placedDate else {
                undated.append(completion)
                continue
            }
            if placed.year == year {
                completionsByDate[placed, default: []].append(completion)
            }
        }

        undated.sort(by: completionSortOrder)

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

            for dayNum in 1...daysInMonth {
                let date = CalendarDate(year: year, month: monthIndex, day: dayNum)
                let dayCompletions = (completionsByDate[date] ?? []).sorted(by: completionSortOrder)
                monthCompletions.append(contentsOf: dayCompletions)
                days.append(LookbackDayData(
                    date: date,
                    isToday: date == today,
                    isFuture: date > today,
                    completions: dayCompletions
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
                completions: monthCompletions
            ))
        }

        return LookbackYearData(
            year: year,
            today: today,
            months: months,
            undatedCompletions: undated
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
}
