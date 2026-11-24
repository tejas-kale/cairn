import Darwin
import Foundation
import CairnLibrary
import CairnModel

/// Download and conflict status for a Deepwell item file.
public struct DeepwellFileStatus: Equatable, Sendable {
    public var isDownloaded: Bool
    public var hasUnresolvedConflicts: Bool

    public init(isDownloaded: Bool = true, hasUnresolvedConflicts: Bool = false) {
        self.isDownloaded = isDownloaded
        self.hasUnresolvedConflicts = hasUnresolvedConflicts
    }
}

/// Provides iCloud download and conflict state for files in a Deepwell library.
public protocol DeepwellFileStatusProviding: Sendable {
    func status(for url: URL) -> DeepwellFileStatus
}

/// Default file status provider reading `URLResourceValues` and `NSFileVersion`.
public struct SystemDeepwellFileStatusProvider: DeepwellFileStatusProviding {
    public init() {}

    public func status(for url: URL) -> DeepwellFileStatus {
        let values = try? url.resourceValues(forKeys: [
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemHasUnresolvedConflictsKey,
        ])
        let isDownloaded = values?.ubiquitousItemDownloadingStatus != .notDownloaded
        let hasVersionConflict = !(NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?.isEmpty ?? true)
        let hasUnresolvedConflicts = (values?.ubiquitousItemHasUnresolvedConflicts == true) || hasVersionConflict
        return DeepwellFileStatus(
            isDownloaded: isDownloaded,
            hasUnresolvedConflicts: hasUnresolvedConflicts
        )
    }
}

/// Reads finished items (`status: done`) from Deepwell's library folder using read-only coordinated reads (spec §8).
public enum DeepwellReader {
    /// Scans all `.md` files in `folderURL` (recursively) using `CoordinatedFile.readString` without modifying any files.
    public static func readAll(
        in folderURL: URL,
        siteLists: SiteLists = .default,
        fileStatusProvider: DeepwellFileStatusProviding = SystemDeepwellFileStatusProvider(),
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
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        let rootComponents = resolvedRoot.pathComponents
        var pieces: [Piece] = []
        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            let resourceValues = try? fileURL.resourceValues(forKeys: Set(keys))

            if resourceValues?.isDirectory == true || fileURL.hasDirectoryPath {
                if shouldSkipDirectory(named: name) {
                    enumerator.skipDescendants()
                }
                continue
            }

            let relativeComponents = fileURL.pathComponents.dropFirst(rootComponents.count)
            if relativeComponents.dropLast().contains(where: { shouldSkipDirectory(named: $0) }) {
                continue
            }

            guard !name.hasSuffix(".icloud"),
                  fileURL.pathExtension.lowercased() == "md",
                  !ItemFileName.isConflictBackup(fileURL) else {
                continue
            }

            let status = fileStatusProvider.status(for: fileURL)
            guard status.isDownloaded, !status.hasUnresolvedConflicts else {
                continue
            }

            if let piece = readPiece(at: fileURL, classifier: classifier) {
                pieces.append(piece)
            }
        }

        return pieces
    }

    /// Reads a single Deepwell Markdown file via `CoordinatedFile.readString` and returns a `Piece` if `status == "done"`.
    public static func readPiece(
        at fileURL: URL,
        classifier: SiteClassifier = SiteClassifier()
    ) -> Piece? {
        guard let content = try? CoordinatedFile.readString(fileURL),
              let fmLines = extractFrontmatterLines(from: content) else {
            return nil
        }

        let entries = YAMLSubset.splitTopLevelEntries(fmLines)
        var rawValues: [String: String] = [:]
        let wantedKeys: Set<String> = ["id", "title", "source_url", "status", "finished_at"]

        for entry in entries {
            let key = entry.key.lowercased()
            guard wantedKeys.contains(key), rawValues[key] == nil else { continue }
            if let node = try? YAMLSubset.parseEntry(entry), let value = node.stringValue {
                rawValues[key] = value
            }
        }

        guard let rawStatus = rawValues["status"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              rawStatus == "done" else {
            return nil
        }

        let rawID = rawValues["id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let itemID = (rawID?.isEmpty == false ? rawID! : fileURL.deletingPathExtension().lastPathComponent)

        let rawTitle = rawValues["title"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
        let title = (rawTitle?.isEmpty == false ? rawTitle! : fallbackTitle)

        let sourceURL: URL?
        if let rawSource = rawValues["source_url"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSource.isEmpty {
            sourceURL = URL(string: rawSource)
        } else {
            sourceURL = nil
        }

        // Spec §8: never use `captured_at` as a finish date; without `finished_at` the piece is undated.
        let finishedAt = rawValues["finished_at"].flatMap(parseCalendarDate)
        let kind = classifier.classify(sourceURL)

        return Piece(
            id: "deepwell:\(itemID)",
            title: title,
            sourceURL: sourceURL,
            kind: kind,
            finishedAt: finishedAt,
            origin: .deepwell(itemID: itemID, url: fileURL)
        )
    }

    private static func shouldSkipDirectory(named name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix(".") || lower == "issues" || lower.hasSuffix(".narration")
    }

    private static func extractFrontmatterLines(from content: String) -> [String]? {
        var normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        let lines = normalized.components(separatedBy: "\n")
        guard let firstLine = lines.first,
              firstLine.trimmingCharacters(in: .whitespaces) == "---" else {
            return nil
        }
        guard let closingIndex = lines.dropFirst().firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "---"
        }) else {
            return nil
        }
        return Array(lines[1..<closingIndex])
    }

    private static func parseCalendarDate(_ raw: String) -> CalendarDate? {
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
