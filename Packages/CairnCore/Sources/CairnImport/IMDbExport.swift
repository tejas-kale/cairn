import Foundation
import CairnLibrary

public enum IMDbImportError: Error, Equatable, LocalizedError, Sendable {
    case noRecognizedCSVFiles

    public var errorDescription: String? {
        switch self {
        case .noRecognizedCSVFiles:
            "No IMDb export was found. Choose your IMDb watchlist, ratings or check-ins CSV."
        }
    }
}

/// Which of IMDb's three exports a CSV file is (spec §6).
public enum IMDbFileKind: String, CaseIterable, Sendable {
    case watchlist
    case ratings
    case checkins
}

/// What a CSV file looks like to the IMDb import.
public enum IMDbFileClassification: Equatable, Sendable {
    case kind(IMDbFileKind)
    /// A watchlist or a check-ins export: the two share a header, so only the owner can tell them apart.
    case ambiguous
    case notIMDb
}

/// Recognises IMDb export files. IMDb names exports with a random UUID, so a file is recognised
/// by its name when that is `watchlist.csv`, `ratings.csv` or `checkins.csv`, and otherwise by its header.
public enum IMDbFileClassifier {
    /// Columns that mark a ratings export, which has no `Position`.
    static let ratingsColumns: Set<String> = ["Const", "Your Rating", "Date Rated", "Title", "Title Type"]
    /// Columns that mark a watchlist or check-ins export.
    static let listColumns: Set<String> = ["Position", "Const", "Created", "Title", "Title Type"]

    public static func classify(fileName: String, csvText: String) -> IMDbFileClassification {
        guard fileName.lowercased().hasSuffix(".csv") else { return .notIMDb }
        if let kind = kind(fileName: fileName) {
            return .kind(kind)
        }
        guard let header = try? CSVParser.header(csvText) else { return .notIMDb }
        let columns = Set(header)
        if columns.isSuperset(of: listColumns) {
            return .ambiguous
        }
        if columns.isSuperset(of: ratingsColumns) {
            return .kind(.ratings)
        }
        return .notIMDb
    }

    static func kind(fileName: String) -> IMDbFileKind? {
        let name = fileName.lowercased()
        guard name.hasSuffix(".csv") else { return nil }
        let stem = String(name.dropLast(4))
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
        // Browsers add " (1)" and the like to repeated downloads.
        let base = stem.replacingOccurrences(of: #"\(\d+\)$"#, with: "", options: .regularExpression)
        switch base {
        case "watchlist": return .watchlist
        case "ratings": return .ratings
        case "checkins": return .checkins
        default: return nil
        }
    }
}

/// One chosen CSV file that looks like part of an IMDb export.
public struct IMDbExportFile: Equatable, Sendable {
    public let url: URL
    public let text: String
    public let classification: IMDbFileClassification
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

    /// Builds the export from classified files. An ambiguous file is used only when `choices` says which it is.
    public init(files: [IMDbExportFile], choices: [URL: IMDbFileKind] = [:]) throws {
        self.init()
        for file in files {
            let kind: IMDbFileKind?
            switch file.classification {
            case .kind(let known): kind = known
            case .ambiguous: kind = choices[file.url]
            case .notIMDb: kind = nil
            }
            switch kind {
            case .watchlist: watchlist = file.text
            case .ratings: ratings = file.text
            case .checkins: checkins = file.text
            case nil: break
            }
        }
        if isEmpty {
            throw IMDbImportError.noRecognizedCSVFiles
        }
    }

    public var isEmpty: Bool {
        watchlist == nil && ratings == nil && checkins == nil
    }

    /// Reads the chosen files, and the files in chosen folders, keeping those that look like IMDb exports.
    public static func readFiles(from urls: [URL], fileManager fm: FileManager = .default) throws -> [IMDbExportFile] {
        var files: [IMDbExportFile] = []
        for url in expandFolders(urls, fileManager: fm) where url.pathExtension.lowercased() == "csv" {
            let data = try CoordinatedFile.read(url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CSVParserError.invalidUTF8
            }
            let classification = IMDbFileClassifier.classify(fileName: url.lastPathComponent, csvText: text)
            if classification != .notIMDb {
                files.append(IMDbExportFile(url: url, text: text, classification: classification))
            }
        }
        return files
    }

    /// Reads an export without asking about ambiguous files, which are left out.
    public static func load(from urls: [URL], fileManager fm: FileManager = .default) throws -> IMDbExport {
        try IMDbExport(files: readFiles(from: urls, fileManager: fm))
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
