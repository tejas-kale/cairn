import Foundation

public protocol ConflictVersionRepresentable {
    var url: URL { get }
    var modificationDate: Date? { get }
    func markResolved()
}

public protocol FileVersionProviding {
    func currentModificationDate(at url: URL) -> Date?
    func unresolvedConflictVersions(at url: URL) -> [ConflictVersionRepresentable]
    func removeOtherVersions(at url: URL) throws
}

private final class SystemConflictVersion: ConflictVersionRepresentable {
    let version: NSFileVersion
    init(_ version: NSFileVersion) { self.version = version }
    var url: URL { version.url }
    var modificationDate: Date? { version.modificationDate }
    func markResolved() { version.isResolved = true }
}

public struct SystemFileVersionProvider: FileVersionProviding {
    public init() {}

    public func currentModificationDate(at url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        if let date = values?.contentModificationDate { return date }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date
    }

    public func unresolvedConflictVersions(at url: URL) -> [ConflictVersionRepresentable] {
        (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map(SystemConflictVersion.init)
    }

    public func removeOtherVersions(at url: URL) throws {
        try NSFileVersion.removeOtherVersionsOfItem(at: url)
    }
}

/// Resolves iCloud file conflicts: newer `modificationDate` wins as current, and older versions are kept as
/// `<stem> (conflict YYYY-MM-DD HH-mm-ss).md` in the same folder before removing the conflict versions.
public enum ConflictResolver {
    public struct Outcome: Equatable, Sendable {
        public var versionsResolved: Int = 0
        public var replacedCurrent: Bool = false
        public var conflictFilesCreated: [URL] = []

        public init(versionsResolved: Int = 0, replacedCurrent: Bool = false, conflictFilesCreated: [URL] = []) {
            self.versionsResolved = versionsResolved
            self.replacedCurrent = replacedCurrent
            self.conflictFilesCreated = conflictFilesCreated
        }
    }

    @discardableResult
    public static func resolve(
        _ url: URL,
        versionProvider: FileVersionProviding = SystemFileVersionProvider(),
        timeZone: TimeZone = .current,
        fileManager fm: FileManager = .default
    ) throws -> Outcome {
        let versions = versionProvider.unresolvedConflictVersions(at: url)
        guard !versions.isEmpty else { return Outcome() }

        let currentDate = versionProvider.currentModificationDate(at: url) ?? Date.distantPast
        let winnerIndex = versions.indices.max { lhs, rhs in
            (versions[lhs].modificationDate ?? Date.distantPast) < (versions[rhs].modificationDate ?? Date.distantPast)
        }
        let winnerDate = winnerIndex.flatMap { versions[$0].modificationDate } ?? Date.distantPast

        var outcome = Outcome(versionsResolved: versions.count)
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension

        if let winnerIdx = winnerIndex, winnerDate > currentDate {
            let winner = versions[winnerIdx]
            let currentData = try CoordinatedFile.read(url)
            let backupURL = uniqueConflictURL(in: folder, stem: stem, ext: ext, date: currentDate, timeZone: timeZone, fileManager: fm)
            try CoordinatedFile.write(currentData, to: backupURL)
            outcome.conflictFilesCreated.append(backupURL)

            for (idx, version) in versions.enumerated() where idx != winnerIdx {
                if let saved = try saveConflictVersion(version, in: folder, stem: stem, ext: ext, fallbackDate: currentDate, timeZone: timeZone, fileManager: fm) {
                    outcome.conflictFilesCreated.append(saved)
                }
            }

            let winnerData = try Data(contentsOf: winner.url)
            try CoordinatedFile.write(winnerData, to: url)
            outcome.replacedCurrent = true
        } else {
            for version in versions {
                if let saved = try saveConflictVersion(version, in: folder, stem: stem, ext: ext, fallbackDate: currentDate, timeZone: timeZone, fileManager: fm) {
                    outcome.conflictFilesCreated.append(saved)
                }
            }
        }

        try CoordinatedFile.coordinateWriting(url) { u in
            for version in versions {
                version.markResolved()
            }
            try versionProvider.removeOtherVersions(at: u)
        }

        return outcome
    }

    private static func saveConflictVersion(
        _ version: ConflictVersionRepresentable,
        in folder: URL,
        stem: String,
        ext: String,
        fallbackDate: Date,
        timeZone: TimeZone,
        fileManager fm: FileManager
    ) throws -> URL? {
        guard let data = try? Data(contentsOf: version.url) else { return nil }
        let date = version.modificationDate ?? fallbackDate
        let dest = uniqueConflictURL(in: folder, stem: stem, ext: ext, date: date, timeZone: timeZone, fileManager: fm)
        try CoordinatedFile.write(data, to: dest)
        return dest
    }

    private static func uniqueConflictURL(
        in folder: URL,
        stem: String,
        ext: String,
        date: Date,
        timeZone: TimeZone,
        fileManager fm: FileManager
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = formatter.string(from: date)
        let suffixExt = ext.isEmpty ? "" : ".\(ext)"

        let base = "\(stem) (conflict \(stamp))\(suffixExt)"
        let primary = folder.appendingPathComponent(base)
        if !fm.fileExists(atPath: primary.path) {
            return primary
        }

        var n = 2
        while true {
            let candidate = folder.appendingPathComponent("\(stem) (conflict \(stamp)) \(n)\(suffixExt)")
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            n += 1
        }
    }
}
