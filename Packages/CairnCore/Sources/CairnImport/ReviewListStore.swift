import Foundation
import CairnModel
import CairnLibrary
import CairnMetadata

public enum ReviewRowStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case pending
    case skipped
    case resolved
}

/// One row from an import CSV that could not be matched with certainty yet (GLOSSARY.md: Review list).
public struct ReviewRow: Identifiable, Hashable, Sendable {
    public var rowKey: String
    public var title: String
    public var creator: String?
    public var year: Int?
    public var rawFields: [String: String]
    public var candidates: [LookupCandidate]
    public var status: ReviewRowStatus

    public var id: String { rowKey }

    public init(
        rowKey: String,
        title: String,
        creator: String? = nil,
        year: Int? = nil,
        rawFields: [String: String] = [:],
        candidates: [LookupCandidate] = [],
        status: ReviewRowStatus = .pending
    ) {
        self.rowKey = rowKey
        self.title = title
        self.creator = creator
        self.year = year
        self.rawFields = rawFields
        self.candidates = candidates
        self.status = status
    }
}

/// An import run's review list stored in `Imports/<service>-<YYYY-MM-DD>.yaml`.
public struct ReviewList: Equatable, Sendable {
    public var service: String
    public var date: CalendarDate
    public var rows: [ReviewRow]

    public init(service: String, date: CalendarDate, rows: [ReviewRow]) {
        self.service = service
        self.date = date
        self.rows = rows
    }

    public var pendingRows: [ReviewRow] {
        rows.filter { $0.status == .pending }
    }
}

public enum ReviewListError: Error, Equatable, LocalizedError, Sendable {
    case invalidFormat(String)
    case rowNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat(let detail):
            "Invalid review list YAML: \(detail)"
        case .rowNotFound(let key):
            "Review row '\(key)' was not found."
        }
    }
}

/// Encodes and decodes `Imports/<service>-<YYYY-MM-DD>.yaml`.
public enum ReviewListCodec {
    public static func encode(_ list: ReviewList) -> String {
        var lines: [String] = []
        lines.append("service: \(YAMLSubset.formatScalar(list.service))")
        lines.append("date: \(list.date.isoString)")
        if list.rows.isEmpty {
            lines.append("rows: []")
            return lines.joined(separator: "\n") + "\n"
        }

        lines.append("rows:")
        for row in list.rows {
            lines.append("  - row_key: \(YAMLSubset.formatScalar(row.rowKey, quoteNumericStrings: true))")
            lines.append("    title: \(YAMLSubset.formatScalar(row.title, quoteNumericStrings: true))")
            if let creator = row.creator, !creator.isEmpty {
                lines.append("    creator: \(YAMLSubset.formatScalar(creator, quoteNumericStrings: true))")
            }
            if let year = row.year {
                lines.append("    year: \(year)")
            }
            lines.append("    status: \(row.status.rawValue)")

            if row.rawFields.isEmpty {
                lines.append("    raw_fields: {}")
            } else {
                lines.append("    raw_fields:")
                for key in row.rawFields.keys.sorted() {
                    let val = row.rawFields[key] ?? ""
                    lines.append("      \(YAMLSubset.formatScalar(key, quoteNumericStrings: true)): \(YAMLSubset.formatScalar(val, quoteNumericStrings: true))")
                }
            }

            if row.candidates.isEmpty {
                lines.append("    candidates: []")
            } else {
                lines.append("    candidates:")
                for candidate in row.candidates {
                    lines.append("      - type: \(candidate.type.rawValue)")
                    lines.append("        title: \(YAMLSubset.formatScalar(candidate.title, quoteNumericStrings: true))")
                    if let creator = candidate.creator, !creator.isEmpty {
                        lines.append("        creator: \(YAMLSubset.formatScalar(creator, quoteNumericStrings: true))")
                    }
                    if let year = candidate.year {
                        lines.append("        year: \(year)")
                    }
                    if let length = candidate.length {
                        lines.append("        length: {\(length.unit.rawValue): \(length.value)}")
                    }
                    if candidate.ids.isEmpty {
                        lines.append("        ids: {}")
                    } else {
                        let pairs = candidate.ids.keys.sorted().map { k in
                            "\(YAMLSubset.formatScalar(k)): \(YAMLSubset.formatScalar(candidate.ids[k] ?? "", quoteNumericStrings: true))"
                        }
                        lines.append("        ids: {\(pairs.joined(separator: ", "))}")
                    }
                    if let link = candidate.link {
                        lines.append("        link: \(YAMLSubset.formatScalar(link.absoluteString))")
                    }
                    if let coverURL = candidate.coverURL {
                        lines.append("        cover_url: \(YAMLSubset.formatScalar(coverURL.absoluteString))")
                    }
                    lines.append("        match_source: \(YAMLSubset.formatScalar(candidate.matchSource))")
                    lines.append("        needs_lookup: \(candidate.needsLookup ? "true" : "false")")
                    if let boundedRun = candidate.boundedRun {
                        lines.append("        bounded_run: \(boundedRun ? "true" : "false")")
                    }
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func decode(_ text: String) throws -> ReviewList {
        let root = try YAMLSubset.parseDocument(text)
        guard root.mapEntries != nil else {
            throw ReviewListError.invalidFormat("expected top-level mapping")
        }
        guard let service = root["service"]?.stringValue, !service.isEmpty else {
            throw ReviewListError.invalidFormat("missing service")
        }
        guard let dateRaw = root["date"]?.stringValue, let date = CalendarDate(isoString: dateRaw) else {
            throw ReviewListError.invalidFormat("missing or invalid date")
        }

        let rowNodes = root["rows"]?.listItems ?? []
        let rows = try rowNodes.map(decodeRow)
        return ReviewList(service: service, date: date, rows: rows)
    }

    private static func decodeRow(_ node: YAMLSubset.Node) throws -> ReviewRow {
        guard node.mapEntries != nil else {
            throw ReviewListError.invalidFormat("expected row mapping")
        }
        guard let rowKey = node["row_key"]?.stringValue, !rowKey.isEmpty else {
            throw ReviewListError.invalidFormat("missing row_key")
        }
        let title = node["title"]?.stringValue ?? ""
        let creator = node["creator"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let year = node["year"]?.stringValue.flatMap(Int.init)
        let statusRaw = node["status"]?.stringValue ?? ReviewRowStatus.pending.rawValue
        guard let status = ReviewRowStatus(rawValue: statusRaw) else {
            throw ReviewListError.invalidFormat("invalid status '\(statusRaw)'")
        }

        var rawFields: [String: String] = [:]
        if let rawEntries = node["raw_fields"]?.mapEntries {
            for (k, v) in rawEntries {
                rawFields[k] = v.stringValue ?? ""
            }
        }

        var candidates: [LookupCandidate] = []
        if let candidateNodes = node["candidates"]?.listItems {
            candidates = try candidateNodes.map(decodeCandidate)
        }

        return ReviewRow(
            rowKey: rowKey,
            title: title,
            creator: creator,
            year: year,
            rawFields: rawFields,
            candidates: candidates,
            status: status
        )
    }

    private static func decodeCandidate(_ node: YAMLSubset.Node) throws -> LookupCandidate {
        guard let typeRaw = node["type"]?.stringValue, let type = ItemType(rawValue: typeRaw) else {
            throw ReviewListError.invalidFormat("invalid candidate type")
        }
        let title = node["title"]?.stringValue ?? ""
        let creator = node["creator"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let year = node["year"]?.stringValue.flatMap(Int.init)

        var length: ItemLength?
        if let entries = node["length"]?.mapEntries, entries.count == 1,
           let unit = LengthUnit(rawValue: entries[0].0),
           let valStr = entries[0].1.stringValue,
           let val = Int(valStr) {
            length = ItemLength(value: val, unit: unit)
        }

        var ids: [String: String] = [:]
        if let idEntries = node["ids"]?.mapEntries {
            for (k, v) in idEntries {
                if let s = v.stringValue {
                    ids[k] = s
                }
            }
        }

        let link = node["link"]?.stringValue.flatMap { URL(string: $0) }
        let coverURL = node["cover_url"]?.stringValue.flatMap { URL(string: $0) }
        let matchSource = node["match_source"]?.stringValue ?? "open_library"
        let needsLookup = node["needs_lookup"]?.stringValue?.lowercased() == "true"
        let boundedRun = node["bounded_run"]?.stringValue.flatMap { raw -> Bool? in
            switch raw.lowercased() {
            case "true": true
            case "false": false
            default: nil
            }
        }

        return LookupCandidate(
            type: type,
            title: title,
            creator: creator,
            year: year,
            length: length,
            ids: ids,
            link: link,
            coverURL: coverURL,
            matchSource: matchSource,
            needsLookup: needsLookup,
            boundedRun: boundedRun
        )
    }
}

/// Reads and writes `<library>/Imports/<service>-<YYYY-MM-DD>.yaml` via `CoordinatedFile`.
public struct ReviewListStore: Sendable {
    public let libraryRoot: URL
    public let importsDirectory: URL

    public init(libraryRoot: URL) {
        self.libraryRoot = libraryRoot
        self.importsDirectory = libraryRoot.appendingPathComponent("Imports", isDirectory: true)
    }

    public func fileURL(service: String, date: CalendarDate) -> URL {
        importsDirectory.appendingPathComponent("\(service)-\(date.isoString).yaml")
    }

    public func load(at url: URL) throws -> ReviewList {
        let text = try CoordinatedFile.readString(url)
        return try ReviewListCodec.decode(text)
    }

    public func save(_ list: ReviewList, to url: URL, fileManager fm: FileManager = .default) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try CoordinatedFile.write(ReviewListCodec.encode(list), to: url)
    }

    public func listFiles(service: String? = nil, fileManager fm: FileManager = .default) throws -> [URL] {
        guard fm.fileExists(atPath: importsDirectory.path) else { return [] }
        let urls = try fm.contentsOfDirectory(
            at: importsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return urls
            .filter { url in
                guard url.pathExtension.lowercased() == "yaml" else { return false }
                if let service {
                    return url.lastPathComponent.hasPrefix("\(service)-")
                }
                return true
            }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    public func loadPendingLists(
        service: String? = nil,
        fileManager fm: FileManager = .default
    ) throws -> [(url: URL, list: ReviewList)] {
        let files = try listFiles(service: service, fileManager: fm)
        var result: [(url: URL, list: ReviewList)] = []
        for url in files {
            if let list = try? load(at: url), !list.pendingRows.isEmpty {
                result.append((url: url, list: list))
            }
        }
        return result
    }

    /// Collects all `rowKey`s marked `.skipped` across all `Imports/<service>-*.yaml` files.
    public func skippedRowKeys(service: String, fileManager fm: FileManager = .default) throws -> Set<String> {
        try rowKeys(service: service, statuses: [.skipped], fileManager: fm)
    }

    /// Collects all `rowKey`s with one of `statuses` across all `Imports/<service>-*.yaml` files.
    public func rowKeys(
        service: String,
        statuses: Set<ReviewRowStatus>,
        fileManager fm: FileManager = .default
    ) throws -> Set<String> {
        let files = try listFiles(service: service, fileManager: fm)
        var keys = Set<String>()
        for url in files {
            if let list = try? load(at: url) {
                for row in list.rows where statuses.contains(row.status) {
                    keys.insert(row.rowKey)
                }
            }
        }
        return keys
    }

    /// Merges newly discovered pending rows into `Imports/<service>-<date>.yaml`,
    /// preserving any existing `.skipped` and `.resolved` rows in that file.
    @discardableResult
    public func mergeAndSave(
        service: String,
        date: CalendarDate,
        newPendingRows: [ReviewRow],
        fileManager fm: FileManager = .default
    ) throws -> URL? {
        let url = fileURL(service: service, date: date)
        let existing: ReviewList? = fm.fileExists(atPath: url.path) ? (try? load(at: url)) : nil

        if existing == nil && newPendingRows.isEmpty {
            return nil
        }

        var mergedRows: [ReviewRow] = []
        var indexByKey: [String: Int] = [:]

        if let existing {
            for row in existing.rows {
                if row.status == .skipped || row.status == .resolved {
                    indexByKey[row.rowKey] = mergedRows.count
                    mergedRows.append(row)
                }
            }
        }

        for row in newPendingRows {
            if let existingIdx = indexByKey[row.rowKey] {
                // Never overwrite skipped rows back to pending
                if mergedRows[existingIdx].status == .skipped {
                    continue
                }
                mergedRows[existingIdx] = row
            } else {
                indexByKey[row.rowKey] = mergedRows.count
                mergedRows.append(row)
            }
        }

        let list = ReviewList(service: service, date: date, rows: mergedRows)
        try save(list, to: url, fileManager: fm)
        return url
    }

    @discardableResult
    public func updateRowStatus(rowKey: String, status: ReviewRowStatus, in url: URL) throws -> ReviewList {
        var updatedList: ReviewList?
        try CoordinatedFile.update(url) { current in
            var list = try ReviewListCodec.decode(current)
            guard let index = list.rows.firstIndex(where: { $0.rowKey == rowKey }) else {
                throw ReviewListError.rowNotFound(rowKey)
            }
            list.rows[index].status = status
            updatedList = list
            return ReviewListCodec.encode(list)
        }
        guard let updatedList else {
            throw ReviewListError.rowNotFound(rowKey)
        }
        return updatedList
    }
}
