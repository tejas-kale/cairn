import Foundation

public enum CSVParserError: Error, Equatable, LocalizedError, Sendable {
    case invalidUTF8
    case unterminatedQuote

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            "The CSV file is not valid UTF-8."
        case .unterminatedQuote:
            "The CSV file contains an unterminated quoted field."
        }
    }
}

/// One CSV data row keyed by trimmed header name with case-insensitive lookup.
public struct CSVRow: Equatable, Hashable, Sendable {
    public let fields: [String: String]
    private let normalizedFields: [String: String]

    public init(fields: [String: String]) {
        self.fields = fields
        var normalized: [String: String] = [:]
        normalized.reserveCapacity(fields.count)
        for (key, value) in fields {
            let normKey = Self.normalizeHeader(key)
            if !normKey.isEmpty, normalized[normKey] == nil {
                normalized[normKey] = value
            }
        }
        self.normalizedFields = normalized
    }

    public subscript(_ column: String) -> String? {
        normalizedFields[Self.normalizeHeader(column)]
    }

    private static func normalizeHeader(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// RFC 4180 CSV parser supporting quoted commas, escaped quotes (`""`), embedded newlines, and UTF-8 BOM.
public enum CSVParser {
    public static func parse(_ data: Data) throws -> [CSVRow] {
        guard let text = String(data: data, encoding: .utf8) else {
            throw CSVParserError.invalidUTF8
        }
        return try parse(text)
    }

    public static func parse(_ rawText: String) throws -> [CSVRow] {
        var text = rawText
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return [] }

        let records = try parseRecords(text)
        guard let headerRecord = records.first else { return [] }
        let headers = headerRecord.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard headers.contains(where: { !$0.isEmpty }) else { return [] }

        var rows: [CSVRow] = []
        rows.reserveCapacity(max(0, records.count - 1))

        for record in records.dropFirst() {
            var dict: [String: String] = [:]
            dict.reserveCapacity(headers.count)
            for (index, header) in headers.enumerated() where !header.isEmpty {
                let value = index < record.count ? record[index] : ""
                if dict[header] == nil {
                    dict[header] = value
                }
            }
            rows.append(CSVRow(fields: dict))
        }
        return rows
    }

    /// The trimmed column names of the first record, or an empty list for an empty file.
    public static func header(_ rawText: String) throws -> [String] {
        var text = rawText
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        return try parseRecords(String(firstLine)).first?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? []
    }

    private static func parseRecords(_ text: String) throws -> [[String]] {
        let scalars = Array(text.unicodeScalars)
        var records: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        var atFieldStart = true
        var rowHadQuotes = false
        var idx = 0

        func finishField() {
            currentRow.append(currentField)
            currentField = ""
            atFieldStart = true
        }

        func finishRow() {
            finishField()
            let isBlankLine = currentRow.count == 1 && currentRow[0].isEmpty && !rowHadQuotes
            if !isBlankLine {
                records.append(currentRow)
            }
            currentRow = []
            rowHadQuotes = false
        }

        while idx < scalars.count {
            let scalar = scalars[idx]
            idx += 1

            if inQuotes {
                if scalar == "\"" {
                    if idx < scalars.count, scalars[idx] == "\"" {
                        currentField.append("\"")
                        idx += 1
                    } else {
                        inQuotes = false
                    }
                } else if scalar == "\r" {
                    if idx < scalars.count, scalars[idx] == "\n" {
                        idx += 1
                    }
                    currentField.append("\n")
                } else {
                    currentField.unicodeScalars.append(scalar)
                }
                continue
            }

            if atFieldStart, scalar == "\"" {
                inQuotes = true
                atFieldStart = false
                rowHadQuotes = true
                continue
            }

            atFieldStart = false
            switch scalar {
            case ",":
                finishField()
            case "\r":
                if idx < scalars.count, scalars[idx] == "\n" {
                    idx += 1
                }
                finishRow()
            case "\n":
                finishRow()
            default:
                currentField.unicodeScalars.append(scalar)
            }
        }

        if inQuotes {
            throw CSVParserError.unterminatedQuote
        }

        if !currentRow.isEmpty || !currentField.isEmpty || rowHadQuotes {
            finishRow()
        }

        return records
    }
}
