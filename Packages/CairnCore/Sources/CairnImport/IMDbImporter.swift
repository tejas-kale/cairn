import Foundation
import CairnModel
import CairnLibrary
import CairnMetadata
import CairnQueue

public enum IMDbImportError: Error, Equatable, LocalizedError, Sendable {
    case noRecognizedCSVFiles

    public var errorDescription: String? {
        switch self {
        case .noRecognizedCSVFiles:
            "No IMDb export was found. Choose watchlist.csv, ratings.csv or checkins.csv."
        }
    }
}

/// The CSV files of one IMDb export. Every file is optional (spec §6).
public struct IMDbExport: Equatable, Sendable {
    public var watchlist: String?
    public var ratings: String?
    public var checkins: String?

    public init(watchlist: String? = nil, ratings: String? = nil, checkins: String? = nil) {
        self.watchlist = watchlist
        self.ratings = ratings
        self.checkins = checkins
    }

    public var isEmpty: Bool {
        watchlist == nil && ratings == nil && checkins == nil
    }

    /// Reads `watchlist.csv`, `ratings.csv` and `checkins.csv` from the chosen files or folders.
    /// Other files are ignored, and any of the three may be missing.
    public static func load(from urls: [URL], fileManager fm: FileManager = .default) throws -> IMDbExport {
        var export = IMDbExport()
        for url in expandFolders(urls, fileManager: fm) {
            guard let kind = FileKind(fileName: url.lastPathComponent) else { continue }
            let data = try CoordinatedFile.read(url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CSVParserError.invalidUTF8
            }
            switch kind {
            case .watchlist: export.watchlist = text
            case .ratings: export.ratings = text
            case .checkins: export.checkins = text
            }
        }
        if export.isEmpty {
            throw IMDbImportError.noRecognizedCSVFiles
        }
        return export
    }

    enum FileKind {
        case watchlist
        case ratings
        case checkins

        init?(fileName: String) {
            let name = fileName.lowercased()
            guard name.hasSuffix(".csv") else { return nil }
            let stem = String(name.dropLast(4))
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: "_", with: "")
                .replacingOccurrences(of: " ", with: "")
            // Browsers add " (1)" and the like to repeated downloads.
            let base = stem.replacingOccurrences(of: #"\(\d+\)$"#, with: "", options: .regularExpression)
            switch base {
            case "watchlist": self = .watchlist
            case "ratings": self = .ratings
            case "checkins": self = .checkins
            default: return nil
            }
        }
    }

    private static func expandFolders(_ urls: [URL], fileManager fm: FileManager) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
                result.append(contentsOf: children.sorted { $0.lastPathComponent < $1.lastPathComponent })
            } else {
                result.append(url)
            }
        }
        return result
    }
}

/// Imports IMDb CSV exports (`watchlist.csv`, `ratings.csv`, `checkins.csv`) into Cairn's library and
/// `Imports/imdb-<date>.yaml` review list (spec §6).
///
/// Column names follow the research on the `research/imdb-export` branch: `Const`, `Created`, `Title`,
/// `Title Type`, `Year`, `Directors`, `Your Rating`, `Position` and `URL`. `Date Rated` is never read.
public struct IMDbImporter: Sendable {
    public static let serviceName = "imdb"

    /// Keys Cairn adds to a review row's raw fields, so the row can be resolved later without the CSVs.
    enum ReviewKey {
        static let sources = "Cairn Sources"
        static let watchlistAdded = "Cairn Watchlist Added"
        static let checkinDates = "Cairn Check-in Dates"
        static let rating = "Cairn Rating"
    }

    /// Everything one IMDb export says about one title (`tconst`), across all three files.
    struct TitleRecord {
        let tconst: String
        var title: String
        var titleType: String?
        var directors: String?
        var year: Int?
        var rawFields: [String: String]
        var orderIndex: Int
        var onWatchlist = false
        var watchlistAdded: CalendarDate?
        var position: Int?
        var checkinDays: [FuzzyDate] = []
        var rated = false
        var rating: Rating?

        var isEpisode: Bool { IMDbImporter.isEpisodeTitleType(titleType) }
    }

    /// What one Cairn item should hold after merging every title record that points at it.
    ///
    /// Episode rows only ever start a series: their check-ins (or, without one, their rating) give an
    /// in-progress attempt dated to the earliest episode check-in. They never finish the series and their
    /// ratings are never the series' rating.
    struct TargetState {
        var isOnWatchlist = false
        var watchlistAdded: CalendarDate?
        var position: Int = .max
        var orderIndex: Int = .max
        var checkinCounts: [(day: FuzzyDate, count: Int)] = []
        var rated = false
        var rating: Rating?
        var imdbID: String?
        /// Whether any episode was checked in or rated, so the series is being watched.
        var hasEpisodeActivity = false
        /// The earliest day an episode was checked in, if any check-in has a day.
        var earliestEpisodeDay: CalendarDate?

        init(records: [TitleRecord]) {
            var counts: [FuzzyDate: Int] = [:]
            var dayOrder: [FuzzyDate] = []
            for record in records {
                if record.onWatchlist {
                    isOnWatchlist = true
                    let added = record.watchlistAdded
                    if let added, watchlistAdded.map({ added < $0 }) ?? true {
                        watchlistAdded = added
                    }
                    if let position = record.position {
                        self.position = min(self.position, position)
                    }
                }
                orderIndex = min(orderIndex, record.orderIndex)
                if record.isEpisode {
                    if !record.checkinDays.isEmpty || record.rated {
                        hasEpisodeActivity = true
                    }
                    for case let .day(year, month, day) in record.checkinDays {
                        let date = CalendarDate(year: year, month: month, day: day)
                        if earliestEpisodeDay.map({ date < $0 }) ?? true {
                            earliestEpisodeDay = date
                        }
                    }
                    continue
                }
                for day in record.checkinDays {
                    if !dayOrder.contains(day) {
                        dayOrder.append(day)
                    }
                    counts[day, default: 0] += 1
                }
                rated = rated || record.rated
                if rating == nil { rating = record.rating }
                if imdbID == nil { imdbID = record.tconst }
            }
            checkinCounts = dayOrder.map { (day: $0, count: counts[$0] ?? 0) }
        }

        /// When the episode watch started: the earliest episode check-in, or unknown.
        var episodeWatchStart: FuzzyDate {
            earliestEpisodeDay.map { FuzzyDate.day($0) } ?? .unknown
        }
    }

    public let libraryStore: LibraryStore
    public let reviewListStore: ReviewListStore
    private let tmdbClient: TMDBClient?
    private let today: @Sendable () -> CalendarDate

    public init(
        libraryStore: LibraryStore,
        reviewListStore: ReviewListStore? = nil,
        tmdbClient: TMDBClient? = nil,
        today: @escaping @Sendable () -> CalendarDate = { CalendarDate.today() }
    ) {
        self.libraryStore = libraryStore
        self.reviewListStore = reviewListStore ?? ReviewListStore(libraryRoot: libraryStore.root)
        self.tmdbClient = tmdbClient
        self.today = today
    }

    // MARK: - Import

    /// Imports the IMDb CSVs among `urls` (files or folders). Missing files are fine; at least one must be present.
    public func importFiles(
        at urls: [URL],
        onProgress: (@Sendable (ImportProgress) -> Void)? = nil
    ) async throws -> IMDbImportReport {
        let export = try IMDbExport.load(from: urls)
        return try await importCSVs(
            watchlist: export.watchlist,
            ratings: export.ratings,
            checkins: export.checkins,
            onProgress: onProgress
        )
    }

    public func importCSVs(
        watchlist: String? = nil,
        ratings: String? = nil,
        checkins: String? = nil,
        onProgress: (@Sendable (ImportProgress) -> Void)? = nil
    ) async throws -> IMDbImportReport {
        let watchlistRows = try watchlist.map { try CSVParser.parse($0) } ?? []
        let checkinRows = try checkins.map { try CSVParser.parse($0) } ?? []
        let ratingRows = try ratings.map { try CSVParser.parse($0) } ?? []

        try libraryStore.initializeIfNeeded()
        var snapshot = try libraryStore.loadAll()
        let importDate = today()
        let skippedKeys = try reviewListStore.rowKeys(service: Self.serviceName, statuses: [.skipped])
        let resolvedKeys = try reviewListStore.rowKeys(service: Self.serviceName, statuses: [.resolved])

        var report = IMDbImportReport()
        let (records, unreadableRows) = Self.collectRecords(
            watchlist: watchlistRows,
            checkins: checkinRows,
            ratings: ratingRows
        )
        report.skippedCount += unreadableRows

        // Resolve every title to an existing item, a new item from TMDB, or the review list.
        var targets: [String: (existingID: UUID?, candidate: LookupCandidate?, records: [TitleRecord])] = [:]
        var targetOrder: [String] = []
        var pendingReviewRows: [ReviewRow] = []
        var lookupCache: [String: LookupCandidate?] = [:]

        for (index, record) in records.enumerated() {
            try Task.checkCancellation()
            onProgress?(ImportProgress(processed: index, total: records.count, currentTitle: record.title))

            if skippedKeys.contains(record.tconst) || isIgnored(["imdb": record.tconst], config: snapshot.config) {
                report.skippedCount += 1
                continue
            }

            if !record.isEpisode,
               let existing = snapshot.items.first(where: { $0.item.ids["imdb"] == record.tconst }) {
                Self.addRecord(record, toTarget: "item:\(existing.id)", existingID: existing.id, candidate: nil,
                               targets: &targets, order: &targetOrder)
                continue
            }

            let candidate: LookupCandidate?
            if let cached = lookupCache[record.tconst] {
                candidate = cached
            } else {
                candidate = try await findOnTMDB(record.tconst)
                lookupCache[record.tconst] = candidate
            }

            guard let candidate else {
                // A row the owner already resolved stays resolved; its item is matched by `imdb` id above.
                if !resolvedKeys.contains(record.tconst) {
                    pendingReviewRows.append(Self.makeReviewRow(from: record))
                }
                continue
            }
            if isIgnored(candidate.ids, config: snapshot.config) {
                report.skippedCount += 1
                continue
            }
            if let existing = Self.findExisting(for: candidate, in: snapshot.items) {
                Self.addRecord(record, toTarget: "item:\(existing.id)", existingID: existing.id, candidate: nil,
                               targets: &targets, order: &targetOrder)
            } else {
                let key = "new:\(candidate.type.rawValue):\(candidate.ids["tmdb"] ?? candidate.ids["imdb"] ?? record.tconst)"
                Self.addRecord(record, toTarget: key, existingID: nil, candidate: candidate,
                               targets: &targets, order: &targetOrder)
            }
        }

        // Write the items.
        var newlyQueued: [(state: TargetState, id: UUID)] = []
        for key in targetOrder {
            guard let target = targets[key] else { continue }
            let state = TargetState(records: target.records)
            if let existingID = target.existingID {
                guard let index = snapshot.items.firstIndex(where: { $0.id == existingID }) else { continue }
                var item = snapshot.items[index].item
                if Self.apply(state, to: &item) {
                    snapshot.items[index] = try libraryStore.mutateItem(snapshot.items[index]) { $0 = item }
                    report.updatedCount += 1
                }
            } else if let candidate = target.candidate {
                let item = Self.makeNewItem(from: candidate, state: state, importDate: importDate)
                let stored = try libraryStore.addItem(ItemDocument(item: item, body: ""), queuePosition: .bottom)
                snapshot.items.append(stored)
                if stored.item.status == .queued {
                    newlyQueued.append((state, stored.id))
                }
                report.addedCount += 1
            }
        }

        if !newlyQueued.isEmpty {
            try orderNewlyQueuedAtBottom(newlyQueued)
        }

        onProgress?(ImportProgress(processed: records.count, total: records.count, currentTitle: ""))

        let reviewURL = try reviewListStore.mergeAndSave(
            service: Self.serviceName,
            date: importDate,
            newPendingRows: pendingReviewRows
        )
        if let reviewURL {
            let pendingCount = try reviewListStore.load(at: reviewURL).pendingRows.count
            report.reviewCount = pendingCount
            if pendingCount > 0 {
                report.reviewListURL = reviewURL
            }
        }
        return report
    }

    // MARK: - Review List Resolution

    /// Resolves a review row with a chosen film or series. An episode row's match should be its series.
    @discardableResult
    public func resolveRowWithMatch(
        _ row: ReviewRow,
        candidate: LookupCandidate,
        in reviewListURL: URL
    ) async throws -> StoredItem {
        var hydrated = candidate
        if candidate.needsLookup, let tmdbClient,
           let found = try await tmdbClient.lookup(candidate: candidate) {
            hydrated = found
        }

        let record = Self.record(from: row)
        let state = TargetState(records: [record])
        let snapshot = try libraryStore.loadAll()
        let stored: StoredItem
        if let existing = Self.findExisting(for: hydrated, in: snapshot.items)
            ?? (record.isEpisode ? nil : snapshot.items.first { $0.item.ids["imdb"] == record.tconst }) {
            var item = existing.item
            if Self.apply(state, to: &item) {
                stored = try libraryStore.mutateItem(existing) { $0 = item }
            } else {
                stored = existing
            }
        } else {
            let item = Self.makeNewItem(from: hydrated, state: state, importDate: today())
            stored = try libraryStore.addItem(ItemDocument(item: item, body: ""), queuePosition: .bottom)
        }
        try reviewListStore.updateRowStatus(rowKey: row.rowKey, status: .resolved, in: reviewListURL)
        return stored
    }

    /// Resolves a review row by entering the film or series by hand. `lengthValue` is minutes for a film, episodes for a series.
    @discardableResult
    public func resolveRowByHand(
        _ row: ReviewRow,
        type: ItemType,
        title: String,
        creator: String?,
        year: Int?,
        lengthValue: Int?,
        in reviewListURL: URL
    ) throws -> StoredItem {
        let record = Self.record(from: row)
        let state = TargetState(records: [record])

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCreator = creator?.trimmingCharacters(in: .whitespacesAndNewlines)
        let unit: LengthUnit = type == .series ? .episodes : .minutes
        var ids: [String: String] = [:]
        if let imdbID = state.imdbID {
            ids["imdb"] = imdbID
        }
        var item = Item(
            type: type,
            title: cleanTitle.isEmpty ? row.title : cleanTitle,
            creator: (cleanCreator?.isEmpty == false) ? cleanCreator : nil,
            year: year,
            length: lengthValue.flatMap { $0 > 0 ? ItemLength(value: $0, unit: unit) : nil },
            ids: ids,
            added: state.watchlistAdded ?? today(),
            queued: state.isOnWatchlist
        )
        Self.applyToNewItem(state, to: &item)
        let stored = try libraryStore.addItem(ItemDocument(item: item, body: ""), queuePosition: .bottom)
        try reviewListStore.updateRowStatus(rowKey: row.rowKey, status: .resolved, in: reviewListURL)
        return stored
    }

    @discardableResult
    public func skipRow(_ row: ReviewRow, in reviewListURL: URL) throws -> ReviewList {
        try reviewListStore.updateRowStatus(rowKey: row.rowKey, status: .skipped, in: reviewListURL)
    }

    /// The item type a review row most likely is, for prefilling hand entry.
    public static func suggestedItemType(for row: ReviewRow) -> ItemType {
        inferredItemType(titleType: CSVRow(fields: row.rawFields)["Title Type"])
    }

    // MARK: - Parsing

    static func collectRecords(
        watchlist: [CSVRow],
        checkins: [CSVRow],
        ratings: [CSVRow]
    ) -> (records: [TitleRecord], unreadable: Int) {
        var records: [TitleRecord] = []
        var indexByTconst: [String: Int] = [:]
        var unreadable = 0

        func record(for row: CSVRow) -> Int? {
            guard let tconst = extractTconst(from: row) else {
                unreadable += 1
                return nil
            }
            if let index = indexByTconst[tconst] {
                return index
            }
            let index = records.count
            records.append(TitleRecord(
                tconst: tconst,
                title: value(in: row, "Title") ?? value(in: row, "Original Title") ?? tconst,
                titleType: value(in: row, "Title Type"),
                directors: value(in: row, "Directors"),
                year: value(in: row, "Year").flatMap(Int.init),
                rawFields: row.fields,
                orderIndex: index
            ))
            indexByTconst[tconst] = index
            return index
        }

        for row in watchlist {
            guard let i = record(for: row) else { continue }
            let added = parseIMDbDate(value(in: row, "Created"))
            records[i].onWatchlist = true
            if let added, records[i].watchlistAdded.map({ added < $0 }) ?? true {
                records[i].watchlistAdded = added
            }
            if records[i].position == nil {
                records[i].position = value(in: row, "Position").flatMap(Int.init)
            }
        }
        for row in checkins {
            guard let i = record(for: row) else { continue }
            records[i].checkinDays.append(parseIMDbDate(value(in: row, "Created")).map { FuzzyDate.day($0) } ?? .unknown)
        }
        for row in ratings {
            guard let i = record(for: row) else { continue }
            records[i].rated = true
            if let rating = parseRating(value(in: row, "Your Rating")) {
                records[i].rating = rating
            }
        }
        return (records, unreadable)
    }

    static func parseRating(_ raw: String?) -> Rating? {
        guard let raw, let value = Int(raw), (1...10).contains(value) else { return nil }
        return Rating(value: value, scale: 10, origin: .imdb)
    }

    public static func parseIMDbDate(_ raw: String?) -> CalendarDate? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        // Tolerates a time after the date, which check-ins might carry (unverified against a real export).
        return CalendarDate(isoString: String(trimmed.prefix(10)))
    }

    public static func isEpisodeTitleType(_ raw: String?) -> Bool {
        compactTitleType(raw) == "tvepisode"
    }

    public static func inferredItemType(titleType: String?) -> ItemType {
        let compact = compactTitleType(titleType)
        // Export display names ("TV Series", "TV Mini Series") and dataset names ("tvSeries", "tvMiniSeries").
        if compact.contains("series") || compact == "tvepisode" {
            return .series
        }
        return .film
    }

    private static func compactTitleType(_ raw: String?) -> String {
        (raw ?? "")
            .lowercased()
            .filter { $0.isLetter }
    }

    private static func value(in row: CSVRow, _ column: String) -> String? {
        guard let value = row[column]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func extractTconst(from row: CSVRow) -> String? {
        if let raw = value(in: row, "Const")?.lowercased(), isTconst(raw) {
            return raw
        }
        if let raw = value(in: row, "URL"), let url = URL(string: raw) {
            return url.pathComponents.map { $0.lowercased() }.first(where: isTconst)
        }
        return nil
    }

    private static func isTconst(_ text: String) -> Bool {
        text.range(of: #"^tt\d+$"#, options: .regularExpression) != nil
    }

    // MARK: - Review Rows

    static func makeReviewRow(from record: TitleRecord) -> ReviewRow {
        var fields = record.rawFields
        var sources: [String] = []
        if record.onWatchlist { sources.append("watchlist") }
        if !record.checkinDays.isEmpty { sources.append("checkins") }
        if record.rated { sources.append("ratings") }
        fields[ReviewKey.sources] = sources.joined(separator: ",")
        if let added = record.watchlistAdded {
            fields[ReviewKey.watchlistAdded] = added.isoString
        }
        if !record.checkinDays.isEmpty {
            fields[ReviewKey.checkinDates] = record.checkinDays.map { day in
                if case .day(let y, let m, let d) = day {
                    return CalendarDate(year: y, month: m, day: d).isoString
                }
                return "unknown"
            }.joined(separator: ",")
        }
        if let rating = record.rating {
            fields[ReviewKey.rating] = String(rating.value)
        }
        return ReviewRow(
            rowKey: record.tconst,
            title: record.title,
            creator: record.directors,
            year: record.year,
            rawFields: fields,
            candidates: [],
            status: .pending
        )
    }

    static func record(from row: ReviewRow) -> TitleRecord {
        let csv = CSVRow(fields: row.rawFields)
        let sources = Set((csv[ReviewKey.sources] ?? "").split(separator: ",").map(String.init))
        var record = TitleRecord(
            tconst: row.rowKey,
            title: row.title,
            titleType: value(in: csv, "Title Type"),
            directors: row.creator,
            year: row.year,
            rawFields: row.rawFields,
            orderIndex: 0
        )
        record.onWatchlist = sources.contains("watchlist")
        record.watchlistAdded = parseIMDbDate(csv[ReviewKey.watchlistAdded])
        record.position = value(in: csv, "Position").flatMap(Int.init)
        record.checkinDays = (csv[ReviewKey.checkinDates] ?? "")
            .split(separator: ",")
            .map { parseIMDbDate(String($0)).map { FuzzyDate.day($0) } ?? .unknown }
        record.rated = sources.contains("ratings")
        record.rating = parseRating(csv[ReviewKey.rating])
        return record
    }

    // MARK: - Matching & Merging

    private func findOnTMDB(_ tconst: String) async throws -> LookupCandidate? {
        guard let tmdbClient else { return nil }
        do {
            return try await tmdbClient.findByIMDbID(tconst)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A failed lookup sends the row to the review list rather than failing the whole import.
            return nil
        }
    }

    private static func addRecord(
        _ record: TitleRecord,
        toTarget key: String,
        existingID: UUID?,
        candidate: LookupCandidate?,
        targets: inout [String: (existingID: UUID?, candidate: LookupCandidate?, records: [TitleRecord])],
        order: inout [String]
    ) {
        if targets[key] == nil {
            targets[key] = (existingID, candidate, [])
            order.append(key)
        }
        targets[key]?.records.append(record)
    }

    private static func findExisting(for candidate: LookupCandidate, in items: [StoredItem]) -> StoredItem? {
        // TMDB numbers films and series separately, so a TMDB id only matches within one type.
        if let tmdb = candidate.ids["tmdb"], !tmdb.isEmpty,
           let found = items.first(where: { $0.item.type == candidate.type && $0.item.ids["tmdb"] == tmdb }) {
            return found
        }
        if let imdb = candidate.ids["imdb"], !imdb.isEmpty,
           let found = items.first(where: { $0.item.ids["imdb"] == imdb }) {
            return found
        }
        return nil
    }

    private func isIgnored(_ ids: [String: String], config: CairnConfig) -> Bool {
        ids.contains { key, value in
            !value.isEmpty && config.ignoredIDs[key]?.contains(value) == true
        }
    }

    static func makeNewItem(from candidate: LookupCandidate, state: TargetState, importDate: CalendarDate) -> Item {
        var item = candidate.makeItem(
            added: state.watchlistAdded ?? importDate,
            queued: state.isOnWatchlist
        )
        applyToNewItem(state, to: &item)
        return item
    }

    /// Fills a new item from the import. A new item that was watched is not queued, even if it is on the watchlist.
    static func applyToNewItem(_ state: TargetState, to item: inout Item) {
        apply(state, to: &item)
        if !item.attempts.isEmpty {
            item.queued = false
        }
    }

    /// Adds what the import knows and the item lacks. Never replaces a rating, never changes whether the item
    /// is queued, and never adds an attempt the item already has, so running the same import again changes nothing.
    @discardableResult
    static func apply(_ state: TargetState, to item: inout Item) -> Bool {
        var didChange = false
        if item.ids["imdb"] == nil, let imdbID = state.imdbID {
            item.ids["imdb"] = imdbID
            didChange = true
        }
        if item.rating == nil, let rating = state.rating {
            item.rating = rating
            didChange = true
        }

        var newAttempts: [Attempt] = []
        for (day, count) in state.checkinCounts {
            let existing = item.attempts.filter { $0.origin == .imdb && $0.outcome == .finished && $0.end == day }.count
            for _ in 0..<max(0, count - existing) {
                newAttempts.append(Attempt(start: .unknown, end: day, outcome: .finished, origin: .imdb))
            }
        }
        // A rated title was watched at least once, on a day IMDb does not record. Date Rated is not a watch date.
        // Watched episodes mean the series is under way instead.
        if state.rated, state.checkinCounts.isEmpty, !state.hasEpisodeActivity,
           item.openAttemptIndex == nil,
           !item.attempts.contains(where: { $0.outcome == .finished }) {
            newAttempts.append(Attempt(start: .unknown, end: .unknown, outcome: .finished, origin: .imdb))
        }

        if !newAttempts.isEmpty {
            // Keep an open attempt last, so the owner's current watch stays current.
            let insertAt = item.openAttemptIndex ?? item.attempts.endIndex
            item.attempts.insert(contentsOf: newAttempts, at: insertAt)
            didChange = true
        }
        if state.hasEpisodeActivity, applyEpisodeWatch(startingOn: state.episodeWatchStart, to: &item) {
            didChange = true
        }
        return didChange
    }

    /// Starts the series' current watch on `start`, or moves an open watch's start back to it.
    /// Adds nothing once a watch from that start exists, even if the owner has since finished or dropped it.
    private static func applyEpisodeWatch(startingOn start: FuzzyDate, to item: inout Item) -> Bool {
        if let open = item.openAttemptIndex {
            guard case .day(let y, let m, let d) = start else { return false }
            let startDate = CalendarDate(year: y, month: m, day: d)
            if case .day(let oy, let om, let od) = item.attempts[open].start,
               CalendarDate(year: oy, month: om, day: od) <= startDate {
                return false
            }
            item.attempts[open].start = start
            return true
        }
        let alreadyImported = item.attempts.contains {
            $0.start == start && ($0.origin == .imdb || start != .unknown)
        }
        guard !alreadyImported else { return false }
        item.attempts.append(Attempt(start: start, origin: .imdb))
        return true
    }

    private func orderNewlyQueuedAtBottom(_ newlyQueued: [(state: TargetState, id: UUID)]) throws {
        let sortedIDs = newlyQueued
            .sorted { lhs, rhs in
                let lhsAdded = lhs.state.watchlistAdded ?? today()
                let rhsAdded = rhs.state.watchlistAdded ?? today()
                if lhsAdded != rhsAdded { return lhsAdded < rhsAdded }
                if lhs.state.position != rhs.state.position { return lhs.state.position < rhs.state.position }
                return lhs.state.orderIndex < rhs.state.orderIndex
            }
            .map(\.id)
        let newSet = Set(sortedIDs)

        try libraryStore.queueStore.ensureExists()
        try CoordinatedFile.update(libraryStore.queueStore.fileURL) { current in
            var existingOrder = try QueueCodec.decode(current)
            existingOrder.removeAll { newSet.contains($0) }
            existingOrder.append(contentsOf: sortedIDs)
            return QueueCodec.encode(existingOrder)
        }
    }
}
