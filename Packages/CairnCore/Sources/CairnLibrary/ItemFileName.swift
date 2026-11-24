import Foundation
import CairnModel

/// Generates immutable item filenames (`Title (Year).md`, clash -> `Title (Year, Creator).md`, then numeric suffix).
public enum ItemFileName {
    private static let conflictPattern = try! NSRegularExpression(
        pattern: #" \(conflict \d{4}-\d{2}-\d{2} \d{2}-\d{2}-\d{2}\)(?: \d+)?$"#
    )

    /// Returns a unique filename within `folder` for a newly created `item`. Never called on updates.
    public static func make(for item: Item, in folder: URL, fileManager fm: FileManager = .default) -> String {
        let title = sanitize(item.title, fallback: "Untitled")
        let creator = item.creator.map { sanitize($0, fallback: "") }.flatMap { $0.isEmpty ? nil : $0 }

        let baseStem: String
        if let year = item.year {
            baseStem = "\(title) (\(year))"
        } else {
            baseStem = title
        }

        let existing = existingLowercasedNames(in: folder, fileManager: fm)
        func available(_ candidate: String) -> Bool {
            !existing.contains(candidate.lowercased()) && !fm.fileExists(atPath: folder.appendingPathComponent(candidate).path)
        }

        let primary = "\(baseStem).md"
        if available(primary) {
            return primary
        }

        let clashStem: String
        if let creator {
            if let year = item.year {
                clashStem = "\(title) (\(year), \(creator))"
            } else {
                clashStem = "\(title) (\(creator))"
            }
            let withCreator = "\(clashStem).md"
            if available(withCreator) {
                return withCreator
            }
        } else {
            clashStem = baseStem
        }

        var suffix = 2
        while true {
            let candidate = "\(clashStem) \(suffix).md"
            if available(candidate) {
                return candidate
            }
            suffix += 1
        }
    }

    public static func isConflictBackup(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
        return conflictPattern.firstMatch(in: stem, range: range) != nil
    }

    static func sanitize(_ raw: String, fallback: String) -> String {
        var s = raw
            .replacingOccurrences(of: ":", with: " - ")
            .replacingOccurrences(of: "/", with: " - ")
            .replacingOccurrences(of: "\\", with: " - ")
        s = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let collapsed = s.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if trimmed.count > 160 {
            trimmed = String(trimmed.prefix(160)).trimmingCharacters(in: .whitespaces)
        }
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func existingLowercasedNames(in folder: URL, fileManager fm: FileManager) -> Set<String> {
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.map { $0.lowercased() })
    }
}
