import Darwin
import Foundation
import CairnModel

/// Fast, read-only scanner for Markdown notes in the user's Clippings folder (spec §8).
/// Reads only the YAML frontmatter header and stops at the closing `---`.
public enum ClippingsReader {
    private static let chunkSize = 2048
    private static let maxHeaderBytes = 64 * 1024

    /// Scans all `.md` files in `folderURL` (recursively, skipping hidden entries) without writing anything.
    public static func readAll(
        in folderURL: URL,
        siteLists: SiteLists = .default,
        fileManager fm: FileManager = .default
    ) throws -> [Piece] {
        let resolvedRoot = folderURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: resolvedRoot.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: resolvedRoot.path])
        }
        guard access(resolvedRoot.path, R_OK) == 0 else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: resolvedRoot.path])
        }

        let classifier = SiteClassifier(siteLists: siteLists)
        let rootPath = resolvedRoot.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var entries: [(url: URL, relativePath: String)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "md" else { continue }
            if fileURL.hasDirectoryPath { continue }
            let fullPath = fileURL.path
            let relativePath = fullPath.hasPrefix(rootPrefix)
                ? String(fullPath.dropFirst(rootPrefix.count))
                : fileURL.lastPathComponent
            entries.append((fileURL, relativePath))
        }

        guard !entries.isEmpty else { return [] }

        if entries.count < 64 {
            return entries.compactMap {
                readPiece(at: $0.url, relativePath: $0.relativePath, classifier: classifier)
            }
        }

        let workerCount = min(max(1, ProcessInfo.processInfo.activeProcessorCount), entries.count)
        let batchSize = (entries.count + workerCount - 1) / workerCount
        let lock = NSLock()
        var allPieces: [Piece] = []
        allPieces.reserveCapacity(entries.count)

        DispatchQueue.concurrentPerform(iterations: workerCount) { workerIndex in
            let start = workerIndex * batchSize
            guard start < entries.count else { return }
            let end = min(start + batchSize, entries.count)
            var localPieces: [Piece] = []
            localPieces.reserveCapacity(end - start)
            var buffer = [UInt8](repeating: 0, count: chunkSize)
            for idx in start..<end {
                let entry = entries[idx]
                if let piece = readPiece(
                    at: entry.url,
                    relativePath: entry.relativePath,
                    classifier: classifier,
                    scratchBuffer: &buffer
                ) {
                    localPieces.append(piece)
                }
            }
            lock.lock()
            allPieces.append(contentsOf: localPieces)
            lock.unlock()
        }

        return allPieces
    }

    /// Reads a single `.md` clipping file's frontmatter header and returns a `Piece`.
    public static func readPiece(
        at fileURL: URL,
        relativePath: String? = nil,
        classifier: SiteClassifier = SiteClassifier()
    ) -> Piece? {
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        return readPiece(at: fileURL, relativePath: relativePath, classifier: classifier, scratchBuffer: &buffer)
    }

    private static func readPiece(
        at fileURL: URL,
        relativePath: String?,
        classifier: SiteClassifier,
        scratchBuffer: inout [UInt8]
    ) -> Piece? {
        guard let header = readFrontmatterHeader(at: fileURL, scratchBuffer: &scratchBuffer) else {
            return nil
        }

        let fields = parseFields(from: header)
        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
        let title = (fields.title?.isEmpty == false ? fields.title! : fallbackTitle)

        let sourceURL: URL?
        if let rawSource = fields.source, !rawSource.isEmpty {
            sourceURL = URL(string: rawSource)
        } else {
            sourceURL = nil
        }

        let finishedAt = fields.created.flatMap(parseCreatedDate)
        let kind = classifier.classify(sourceURL)
        let idSuffix = relativePath ?? fileURL.path

        return Piece(
            id: "clipping:\(idSuffix)",
            title: title,
            sourceURL: sourceURL,
            kind: kind,
            finishedAt: finishedAt,
            origin: .clippings(fileURL)
        )
    }

    // MARK: - Header-Only File Reading

    private static func readFrontmatterHeader(at url: URL, scratchBuffer: inout [UInt8]) -> String? {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var data = Data()
        data.reserveCapacity(chunkSize)
        var checkedOpening = false
        var searchStart = 0

        while data.count < maxHeaderBytes {
            let bytesRead = scratchBuffer.withUnsafeMutableBytes { rawBuf -> Int in
                guard let base = rawBuf.baseAddress else { return -1 }
                return read(fd, base, chunkSize)
            }
            if bytesRead < 0 { return nil }
            if bytesRead == 0 { break }
            data.append(scratchBuffer, count: bytesRead)

            // Strip optional UTF-8 BOM on first chunk
            if !checkedOpening, data.count >= 3,
               data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF {
                data.removeFirst(3)
            }

            if !checkedOpening {
                if let firstNewline = data.firstIndex(of: 0x0A) {
                    guard isDelimiterLine(data[..<firstNewline]) else {
                        return ""
                    }
                    checkedOpening = true
                    searchStart = data.index(after: firstNewline)
                } else if data.count > 16 {
                    return ""
                } else {
                    continue
                }
            }

            if checkedOpening, let closingRange = findClosingDelimiter(in: data, from: searchStart) {
                let headerSlice = data[searchStart..<closingRange.lowerBound]
                return String(data: headerSlice, encoding: .utf8) ?? ""
            }

            // Re-scan from slightly before the end of the previous buffer so split `\n---` across chunks is found
            searchStart = max(0, data.count - 8)
        }

        return ""
    }

    private static func findClosingDelimiter(in data: Data, from start: Int) -> Range<Int>? {
        var lineStart = start
        while lineStart > 0 && data[lineStart - 1] != 0x0A {
            lineStart -= 1
        }

        while lineStart < data.count {
            let lineEnd = data[lineStart...].firstIndex(of: 0x0A) ?? data.count
            if isDelimiterLine(data[lineStart..<lineEnd]) {
                return lineStart..<lineEnd
            }
            if lineEnd == data.count { break }
            lineStart = lineEnd + 1
        }
        return nil
    }

    private static func isDelimiterLine(_ slice: Data.SubSequence) -> Bool {
        var i = slice.startIndex
        var end = slice.endIndex
        while end > i {
            let prev = slice.index(before: end)
            let b = slice[prev]
            if b == 0x0D || b == 0x20 || b == 0x09 {
                end = prev
            } else {
                break
            }
        }
        while i < end {
            let b = slice[i]
            if b == 0x20 || b == 0x09 {
                i = slice.index(after: i)
            } else {
                break
            }
        }
        guard slice.distance(from: i, to: end) == 3 else { return false }
        let b0 = slice[i]
        let b1 = slice[slice.index(after: i)]
        let b2 = slice[slice.index(i, offsetBy: 2)]
        return b0 == 0x2D && b1 == 0x2D && b2 == 0x2D
    }

    // MARK: - Frontmatter Field Extraction

    private struct ParsedFields {
        var title: String?
        var source: String?
        var created: String?
    }

    private static func parseFields(from header: String) -> ParsedFields {
        var fields = ParsedFields()
        guard !header.isEmpty else { return fields }

        header.enumerateLines { rawLine, _ in
            guard let first = rawLine.first,
                  first != " ", first != "\t", first != "-", first != "#" else {
                return
            }
            guard let colon = rawLine.firstIndex(of: ":") else { return }
            let key = rawLine[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            guard key == "title" || key == "source" || key == "created" else { return }

            let afterColon = String(rawLine[rawLine.index(after: colon)...])
            let value = parseScalarValue(afterColon)

            switch key {
            case "title":
                if fields.title == nil { fields.title = value }
            case "source":
                if fields.source == nil { fields.source = value }
            case "created":
                if fields.created == nil { fields.created = value }
            default:
                break
            }
        }

        return fields
    }

    private static func parseScalarValue(_ rawAfterColon: String) -> String? {
        let stripped = stripInlineComment(rawAfterColon).trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.isEmpty || stripped == "null" || stripped == "~" {
            return nil
        }
        if stripped.hasPrefix("\""), stripped.hasSuffix("\""), stripped.count >= 2 {
            let inner = String(stripped.dropFirst().dropLast())
            let unescaped = inner
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return unescaped.isEmpty ? nil : unescaped
        }
        if stripped.hasPrefix("'"), stripped.hasSuffix("'"), stripped.count >= 2 {
            let inner = String(stripped.dropFirst().dropLast())
                .replacingOccurrences(of: "''", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? nil : inner
        }
        return stripped
    }

    private static func stripInlineComment(_ raw: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var prevWasSpace = true
        var idx = raw.startIndex

        while idx < raw.endIndex {
            let ch = raw[idx]
            if inDouble {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else {
                if ch == "\"" { inDouble = true }
                else if ch == "'" { inSingle = true }
                else if ch == "#", prevWasSpace {
                    return String(raw[..<idx])
                }
            }
            prevWasSpace = (ch == " " || ch == "\t")
            idx = raw.index(after: idx)
        }
        return raw
    }

    private static func parseCreatedDate(_ raw: String) -> CalendarDate? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let prefix10 = String(trimmed.prefix(10))
        guard let date = CalendarDate(isoString: prefix10) else { return nil }
        if trimmed.count == 10 {
            return date
        }
        let sep = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 10)]
        if sep == "T" || sep == "t" || sep == " " {
            return date
        }
        return nil
    }
}
