import Foundation
import CairnModel
import CairnLibrary
import CairnMetadata
import CairnQueue

public struct ImportProgress: Equatable, Sendable {
    public let processed: Int
    public let total: Int
    public let currentTitle: String

    public init(processed: Int, total: Int, currentTitle: String) {
        self.processed = processed
        self.total = total
        self.currentTitle = currentTitle
    }
}

public struct ImportReport: Equatable, Sendable {
    public var addedCount: Int
    public var updatedCount: Int
    public var skippedCount: Int
    public var reviewCount: Int
    public var reviewListURL: URL?

    public init(
        addedCount: Int = 0,
        updatedCount: Int = 0,
        skippedCount: Int = 0,
        reviewCount: Int = 0,
        reviewListURL: URL? = nil
    ) {
        self.addedCount = addedCount
        self.updatedCount = updatedCount
        self.skippedCount = skippedCount
        self.reviewCount = reviewCount
        self.reviewListURL = reviewListURL
    }
}

public typealias GoodreadsImportReport = ImportReport
public typealias IMDbImportReport = ImportReport

/// Imports a Goodreads library CSV export into Cairn's library and `Imports/goodreads-<date>.yaml` review list (spec §6).
public struct GoodreadsImporter: Sendable {
    public static let serviceName = "goodreads"

    private enum Shelf: String {
        case read
        case currentlyReading = "currently-reading"
        case toRead = "to-read"
    }

    private struct ParsedRow {
        let index: Int
        let rowKey: String
        let bookID: String?
        let title: String
        let author: String?
        let isbn13: String?
        let shelf: Shelf
        let readCount: Int
        let dateRead: FuzzyDate
        let dateAdded: CalendarDate
        let rating: Rating?
        let format: AttemptFormat?
        let pages: Int?
        let year: Int?
        let body: String
        let rawFields: [String: String]
    }

    public let libraryStore: LibraryStore
    public let reviewListStore: ReviewListStore
    private let bookLookup: any MetadataSource
    private let today: @Sendable () -> CalendarDate

    public init(
        libraryStore: LibraryStore,
        reviewListStore: ReviewListStore? = nil,
        bookLookup: any MetadataSource = OpenLibraryClient(),
        today: @escaping @Sendable () -> CalendarDate = { CalendarDate.today() }
    ) {
        self.libraryStore = libraryStore
        self.reviewListStore = reviewListStore ?? ReviewListStore(libraryRoot: libraryStore.root)
        self.bookLookup = bookLookup
        self.today = today
    }

    public func importFile(
        at url: URL,
        onProgress: (@Sendable (ImportProgress) -> Void)? = nil
    ) async throws -> GoodreadsImportReport {
        let data = try CoordinatedFile.read(url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CSVParserError.invalidUTF8
        }
        return try await importCSV(text, onProgress: onProgress)
    }

    public func importCSV(
        _ csvText: String,
        onProgress: (@Sendable (ImportProgress) -> Void)? = nil
    ) async throws -> GoodreadsImportReport {
        let csvRows = try CSVParser.parse(csvText)
        try libraryStore.initializeIfNeeded()

        var snapshot = try libraryStore.loadAll()
        let skippedKeys = try reviewListStore.skippedRowKeys(service: Self.serviceName)
        let importDate = today()

        var report = GoodreadsImportReport()
        var pendingReviewRows: [ReviewRow] = []
        var newlyQueued: [(added: CalendarDate, orderIndex: Int, id: UUID)] = []

        for (index, csvRow) in csvRows.enumerated() {
            try Task.checkCancellation()

            let rawTitle = (csvRow["Title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            onProgress?(ImportProgress(
                processed: index,
                total: csvRows.count,
                currentTitle: rawTitle.isEmpty ? "Row \(index + 1)" : rawTitle
            ))

            guard let parsed = parseRow(csvRow, index: index, defaultDate: importDate) else {
                report.skippedCount += 1
                continue
            }

            if skippedKeys.contains(parsed.rowKey) || isRowIgnored(parsed, config: snapshot.config) {
                report.skippedCount += 1
                continue
            }

            if let existingIdx = findExistingItemIndex(for: parsed, in: snapshot.items) {
                let existing = snapshot.items[existingIdx]
                if let updated = try applyReimport(parsed, to: existing) {
                    snapshot.items[existingIdx] = updated
                    report.updatedCount += 1
                }
                continue
            }

            // Look up via Open Library: ISBN13 first, then Title + Author.
            switch try await lookupMatch(for: parsed) {
            case .certain(let candidate):
                if isIgnored(ids: candidate.ids, config: snapshot.config) {
                    report.skippedCount += 1
                    continue
                }
                let stored = try createAndStoreItem(from: parsed, candidate: candidate)
                snapshot.items.append(stored)
                if stored.item.status == .queued {
                    newlyQueued.append((added: stored.item.added, orderIndex: parsed.index, id: stored.id))
                }
                report.addedCount += 1

            case .review(let candidates):
                pendingReviewRows.append(ReviewRow(
                    rowKey: parsed.rowKey,
                    title: parsed.title,
                    creator: parsed.author,
                    year: parsed.year,
                    rawFields: parsed.rawFields,
                    candidates: candidates,
                    status: .pending
                ))
            }
        }

        if !newlyQueued.isEmpty {
            try orderNewlyQueuedAtBottom(newlyQueued)
        }

        onProgress?(ImportProgress(processed: csvRows.count, total: csvRows.count, currentTitle: ""))

        let reviewURL = try reviewListStore.mergeAndSave(
            service: Self.serviceName,
            date: importDate,
            newPendingRows: pendingReviewRows
        )
        if let reviewURL {
            let saved = try reviewListStore.load(at: reviewURL)
            let pendingCount = saved.pendingRows.count
            report.reviewCount = pendingCount
            if pendingCount > 0 {
                report.reviewListURL = reviewURL
            }
        }

        return report
    }

    // MARK: - Review List Resolution

    @discardableResult
    public func resolveRowWithMatch(
        _ row: ReviewRow,
        candidate: LookupCandidate,
        in reviewListURL: URL
    ) async throws -> StoredItem {
        let hydrated = candidate.needsLookup
            ? (try await bookLookup.lookup(candidate: candidate) ?? candidate)
            : candidate

        let csvRow = CSVRow(fields: row.rawFields)
        let importDate = today()
        let parsed = parseRow(csvRow, index: 0, defaultDate: importDate)
            ?? fallbackParsedRow(from: row, defaultDate: importDate)

        var snapshot = try libraryStore.loadAll()
        let stored: StoredItem
        if let existingIdx = findExistingItemIndex(for: parsed, in: snapshot.items) {
            stored = try applyReimport(parsed, to: snapshot.items[existingIdx]) ?? snapshot.items[existingIdx]
        } else {
            stored = try createAndStoreItem(from: parsed, candidate: hydrated)
        }
        try reviewListStore.updateRowStatus(rowKey: row.rowKey, status: .resolved, in: reviewListURL)
        return stored
    }

    @discardableResult
    public func resolveRowByHand(
        _ row: ReviewRow,
        title: String,
        creator: String?,
        year: Int?,
        pages: Int?,
        in reviewListURL: URL
    ) throws -> StoredItem {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = cleanTitle.isEmpty ? row.title : cleanTitle
        let cleanCreator = creator?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveCreator = (cleanCreator?.isEmpty == false) ? cleanCreator : nil

        let csvRow = CSVRow(fields: row.rawFields)
        let importDate = today()
        let parsed = parseRow(csvRow, index: 0, defaultDate: importDate)
            ?? fallbackParsedRow(from: row, defaultDate: importDate)

        var ids: [String: String] = [:]
        if let bookID = parsed.bookID, !bookID.isEmpty {
            ids["goodreads"] = bookID
        }
        if let isbn13 = parsed.isbn13, !isbn13.isEmpty {
            ids["isbn13"] = isbn13
        }

        let length = pages.flatMap { $0 > 0 ? ItemLength(value: $0, unit: .pages) : nil }

        var item = Item(
            type: .book,
            title: effectiveTitle,
            creator: effectiveCreator,
            year: year,
            length: length,
            ids: ids,
            added: parsed.dateAdded,
            rating: parsed.rating
        )
        applyInitialShelfState(parsed, to: &item)
        let stored = try libraryStore.addItem(
            ItemDocument(item: item, body: parsed.body),
            queuePosition: .bottom
        )
        try reviewListStore.updateRowStatus(rowKey: row.rowKey, status: .resolved, in: reviewListURL)
        return stored
    }

    @discardableResult
    public func skipRow(_ row: ReviewRow, in reviewListURL: URL) throws -> ReviewList {
        try reviewListStore.updateRowStatus(rowKey: row.rowKey, status: .skipped, in: reviewListURL)
    }

    // MARK: - Static Parsing Helpers

    /// Strips Goodreads spreadsheet formula wrapper `="..."` and normalizes ISBN hyphens/spaces.
    public static func stripISBNFormula(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.hasPrefix("=\"") && value.hasSuffix("\"") && value.count >= 3 {
            value = String(value.dropFirst(2).dropLast())
        } else if value.hasPrefix("=") {
            value = String(value.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }
        let cleaned = value
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Parses Goodreads date (`yyyy/MM/dd` or `yyyy-MM-dd`) into a `CalendarDate`.
    public static func parseGoodreadsDate(_ raw: String?) -> CalendarDate? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let normalized = trimmed.replacingOccurrences(of: "/", with: "-")
        return CalendarDate(isoString: normalized)
    }

    /// Parses Goodreads date into a `FuzzyDate`, returning `.unknown` if blank or unparseable.
    public static func parseGoodreadsFuzzyDate(_ raw: String?) -> FuzzyDate {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return .unknown
        }
        let normalized = trimmed.replacingOccurrences(of: "/", with: "-")
        if let day = CalendarDate(isoString: normalized) {
            return .day(day)
        }
        let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 2, parts[0].count == 4, parts[1].count == 2,
           let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) {
            return .month(year: y, month: m)
        }
        if parts.count == 1, parts[0].count == 4, let y = Int(parts[0]) {
            return .year(year: y)
        }
        return .unknown
    }

    /// Maps Goodreads `Binding` text to Cairn's `AttemptFormat` when clear.
    public static func mapFormat(binding: String?) -> AttemptFormat? {
        guard let raw = binding?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return nil
        }
        if raw.contains("audio") {
            return .audiobook
        }
        if raw.contains("ebook") || raw.contains("e-book") || raw.contains("kindle")
            || raw.contains("nook") || raw.contains("electronic") || raw.contains("digital") {
            return .ebook
        }
        if raw.contains("paper") || raw.contains("hardcover") || raw.contains("hardback")
            || raw.contains("board book") || raw.contains("leather") || raw.contains("spiral")
            || raw.contains("library binding") {
            return .paper
        }
        return nil
    }

    // MARK: - Internal Row Parsing & Matching

    private func parseRow(_ row: CSVRow, index: Int, defaultDate: CalendarDate) -> ParsedRow? {
        let shelfRaw = (row["Exclusive Shelf"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard let shelf = Shelf(rawValue: shelfRaw) else {
            // Custom exclusive shelves (and rows with unrecognized shelf) are ignored (spec §6).
            return nil
        }

        let title = (row["Title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let bookID = row["Book Id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyBookID = (bookID?.isEmpty == false) ? bookID : nil

        let authorRaw = row["Author"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = (authorRaw?.isEmpty == false) ? authorRaw : nil

        let isbn13 = Self.stripISBNFormula(row["ISBN13"])

        let rowKey: String = {
            if let nonEmptyBookID {
                return nonEmptyBookID
            }
            let authorPart = author?.lowercased() ?? ""
            let isbnPart = isbn13 ?? ""
            return "\(title.lowercased())|\(authorPart)|\(isbnPart)"
        }()

        let readCountRaw = row["Read Count"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedReadCount = readCountRaw.flatMap(Int.init) ?? 1
        let readCount = max(1, parsedReadCount)

        let dateRead = Self.parseGoodreadsFuzzyDate(row["Date Read"])
        let dateAdded = Self.parseGoodreadsDate(row["Date Added"]) ?? defaultDate

        let rating: Rating? = {
            guard let raw = row["My Rating"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let val = Int(raw), (1...5).contains(val) else {
                return nil
            }
            return Rating(value: val, scale: 5, origin: .goodreads)
        }()

        let format = Self.mapFormat(binding: row["Binding"])

        let pages = row["Number of Pages"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty
            .flatMap(Int.init)
            .flatMap { $0 > 0 ? $0 : nil }

        let originalYear = row["Original Publication Year"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty
            .flatMap(Int.init)
        let publishedYear = row["Year Published"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty
            .flatMap(Int.init)
        let year = originalYear ?? publishedYear

        let review = row["My Review"]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let notes = row["Private Notes"]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let body: String = {
            switch (review, notes) {
            case let (r?, n?):
                return "\(r)\n\n## Private Notes\n\n\(n)\n"
            case let (r?, nil):
                return "\(r)\n"
            case let (nil, n?):
                return "\(n)\n"
            case (nil, nil):
                return ""
            }
        }()

        return ParsedRow(
            index: index,
            rowKey: rowKey,
            bookID: nonEmptyBookID,
            title: title,
            author: author,
            isbn13: isbn13,
            shelf: shelf,
            readCount: readCount,
            dateRead: dateRead,
            dateAdded: dateAdded,
            rating: rating,
            format: format,
            pages: pages,
            year: year,
            body: body,
            rawFields: row.fields
        )
    }

    private func fallbackParsedRow(from row: ReviewRow, defaultDate: CalendarDate) -> ParsedRow {
        ParsedRow(
            index: 0,
            rowKey: row.rowKey,
            bookID: row.rawFields["Book Id"]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
            title: row.title,
            author: row.creator,
            isbn13: Self.stripISBNFormula(row.rawFields["ISBN13"]),
            shelf: .toRead,
            readCount: 1,
            dateRead: .unknown,
            dateAdded: defaultDate,
            rating: nil,
            format: nil,
            pages: nil,
            year: row.year,
            body: "",
            rawFields: row.rawFields
        )
    }

    private func isRowIgnored(_ row: ParsedRow, config: CairnConfig) -> Bool {
        if let bookID = row.bookID, config.ignoredIDs["goodreads"]?.contains(bookID) == true {
            return true
        }
        if let isbn13 = row.isbn13, config.ignoredIDs["isbn13"]?.contains(isbn13) == true {
            return true
        }
        return false
    }

    private func isIgnored(ids: [String: String], config: CairnConfig) -> Bool {
        for (key, value) in ids where !value.isEmpty {
            if config.ignoredIDs[key]?.contains(value) == true {
                return true
            }
        }
        return false
    }

    private func findExistingItemIndex(for row: ParsedRow, in items: [StoredItem]) -> Int? {
        if let bookID = row.bookID,
           let idx = items.firstIndex(where: { $0.item.ids["goodreads"] == bookID }) {
            return idx
        }
        if let isbn13 = row.isbn13,
           let idx = items.firstIndex(where: { $0.item.ids["isbn13"] == isbn13 }) {
            return idx
        }
        return nil
    }

    // MARK: - Open Library Lookup

    private enum LookupResolution {
        case certain(LookupCandidate)
        case review([LookupCandidate])
    }

    private func lookupMatch(for row: ParsedRow) async throws -> LookupResolution {
        if let isbn13 = row.isbn13 {
            do {
                let result = try await bookLookup.resolve(query: isbn13)
                switch result {
                case .directMatch(let candidate):
                    return .certain(candidate)
                case .candidates(let list) where list.count > 1:
                    return .review(Array(list.prefix(10)))
                case .candidates(let list) where list.count == 1:
                    return .certain(list[0])
                case .candidates:
                    break // Fall through to Title + Author lookup
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through to Title + Author or review list on lookup error
            }
        }

        let searchTitle = Self.stripSeriesSuffix(row.title)
        let query = [searchTitle, row.author].compactMap { $0?.nonEmpty }.joined(separator: " ")
        guard !query.isEmpty else {
            return .review([])
        }

        do {
            let candidates = try await bookLookup.search(query: query)
            if candidates.isEmpty {
                return .review([])
            }
            let exactMatches = deduplicateCandidates(
                candidates.filter { isExactTitleAuthorMatch(candidate: $0, csvTitle: row.title, csvAuthor: row.author) }
            )
            if exactMatches.count == 1 {
                return .certain(exactMatches[0])
            }
            return .review(Array(candidates.prefix(10)))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .review([])
        }
    }

    private func isExactTitleAuthorMatch(
        candidate: LookupCandidate,
        csvTitle: String,
        csvAuthor: String?
    ) -> Bool {
        let strippedCSV = Self.normalizeForMatch(Self.stripSeriesSuffix(csvTitle))
        let fullCSV = Self.normalizeForMatch(csvTitle)
        let candTitle = Self.normalizeForMatch(candidate.title)
        let strippedCand = Self.normalizeForMatch(Self.stripSeriesSuffix(candidate.title))

        let titleMatches = !candTitle.isEmpty && (
            candTitle == strippedCSV ||
            candTitle == fullCSV ||
            strippedCand == strippedCSV
        )
        guard titleMatches else { return false }

        guard let csvAuthor, !csvAuthor.isEmpty else {
            return true
        }
        guard let candCreator = candidate.creator, !candCreator.isEmpty else {
            return false
        }
        let normCSVAuthor = Self.normalizeForMatch(csvAuthor)
        let normCandAuthor = Self.normalizeForMatch(candCreator)
        if normCandAuthor == normCSVAuthor || normCandAuthor.contains(normCSVAuthor) || normCSVAuthor.contains(normCandAuthor) {
            return true
        }
        let csvTokens = Set(normCSVAuthor.split(separator: " "))
        let candTokens = Set(normCandAuthor.split(separator: " "))
        return !csvTokens.isEmpty && csvTokens.isSubset(of: candTokens)
    }

    private func deduplicateCandidates(_ candidates: [LookupCandidate]) -> [LookupCandidate] {
        var seenWorks = Set<String>()
        var result: [LookupCandidate] = []
        for candidate in candidates {
            if let workID = candidate.ids["open_library"], !workID.isEmpty {
                if seenWorks.insert(workID).inserted {
                    result.append(candidate)
                }
            } else {
                result.append(candidate)
            }
        }
        return result
    }

    private static func stripSeriesSuffix(_ title: String) -> String {
        let pattern = #"\s*\([^)]*#[0-9]+[^)]*\)\s*$"#
        return title.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeForMatch(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var cleaned = ""
        cleaned.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                cleaned.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                cleaned.append(" ")
                lastWasSpace = true
            }
        }
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Item Creation & Re-import Merging

    private func createAndStoreItem(from row: ParsedRow, candidate: LookupCandidate) throws -> StoredItem {
        var item = candidate.makeItem(added: row.dateAdded)
        if item.year == nil {
            item.year = row.year
        }
        if item.length == nil, let pages = row.pages {
            item.length = ItemLength(value: pages, unit: .pages)
        }
        if let bookID = row.bookID {
            item.ids["goodreads"] = bookID
        }
        if item.ids["isbn13"] == nil, let isbn13 = row.isbn13 {
            item.ids["isbn13"] = isbn13
        }
        item.rating = row.rating
        applyInitialShelfState(row, to: &item)
        return try libraryStore.addItem(
            ItemDocument(item: item, body: row.body),
            queuePosition: .bottom
        )
    }

    private func applyInitialShelfState(_ row: ParsedRow, to item: inout Item) {
        switch row.shelf {
        case .read:
            item.queued = false
            if row.readCount > 1 {
                for _ in 0..<(row.readCount - 1) {
                    item.attempts.append(Attempt(
                        start: .unknown,
                        end: .unknown,
                        outcome: .finished,
                        format: row.format,
                        origin: .goodreads
                    ))
                }
            }
            item.attempts.append(Attempt(
                start: .unknown,
                end: row.dateRead,
                outcome: .finished,
                format: row.format,
                origin: .goodreads
            ))
        case .currentlyReading:
            item.queued = false
            item.attempts.append(Attempt(
                start: .unknown,
                end: nil,
                outcome: nil,
                paused: false,
                format: row.format,
                origin: .goodreads
            ))
        case .toRead:
            item.queued = true
        }
    }

    private func applyReimport(_ row: ParsedRow, to existing: StoredItem) throws -> StoredItem? {
        var item = existing.item
        var didChange = false

        // Backfill missing IDs only if absent
        if item.ids["goodreads"] == nil, let bookID = row.bookID {
            item.ids["goodreads"] = bookID
            didChange = true
        }
        if item.ids["isbn13"] == nil, let isbn13 = row.isbn13 {
            item.ids["isbn13"] = isbn13
            didChange = true
        }

        // Never overwrite existing rating; only set if currently nil
        if item.rating == nil, let rating = row.rating {
            item.rating = rating
            didChange = true
        }

        switch row.shelf {
        case .read:
            // Finish an existing open Goodreads attempt if present
            if let openIdx = item.openAttemptIndex, item.attempts[openIdx].origin == .goodreads {
                item.attempts[openIdx].outcome = .finished
                item.attempts[openIdx].end = row.dateRead
                item.attempts[openIdx].paused = false
                if item.attempts[openIdx].format == nil {
                    item.attempts[openIdx].format = row.format
                }
                item.queued = false
                didChange = true
            }

            let existingGoodreadsFinished = item.attempts.filter {
                $0.origin == .goodreads && $0.outcome == .finished
            }.count
            let missingCount = row.readCount - existingGoodreadsFinished
            if missingCount > 0 {
                // Only add the new Date Read if not already present on a finished Goodreads attempt
                let hasSameDate = row.dateRead != .unknown && item.attempts.contains {
                    $0.origin == .goodreads && $0.outcome == .finished && $0.end == row.dateRead
                }
                for offset in 0..<missingCount {
                    let isLast = (offset == missingCount - 1)
                    let endDate: FuzzyDate = (isLast && !hasSameDate) ? row.dateRead : .unknown
                    item.attempts.append(Attempt(
                        start: .unknown,
                        end: endDate,
                        outcome: .finished,
                        format: row.format,
                        origin: .goodreads
                    ))
                }
                item.queued = false
                didChange = true
            }

        case .currentlyReading:
            if item.openAttemptIndex == nil && item.attempts.isEmpty {
                item.queued = false
                item.attempts.append(Attempt(
                    start: .unknown,
                    end: nil,
                    outcome: nil,
                    paused: false,
                    format: row.format,
                    origin: .goodreads
                ))
                didChange = true
            }

        case .toRead:
            break
        }

        guard didChange else { return nil }
        // Never overwrite existing Markdown body!
        return try libraryStore.mutateItem(existing) { mutable in
            mutable = item
        }
    }

    private func orderNewlyQueuedAtBottom(_ newlyQueued: [(added: CalendarDate, orderIndex: Int, id: UUID)]) throws {
        let sortedIDs = newlyQueued
            .sorted { lhs, rhs in
                if lhs.added != rhs.added {
                    return lhs.added < rhs.added
                }
                return lhs.orderIndex < rhs.orderIndex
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

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
