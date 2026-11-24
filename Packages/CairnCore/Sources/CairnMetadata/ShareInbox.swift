import Foundation

/// Payload written by the macOS Share Extension and drained by the main Cairn app.
public struct SharedLinkPayload: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let sharedAt: Date

    public init(id: UUID = UUID(), url: URL, sharedAt: Date = Date()) {
        self.id = id
        self.url = url
        self.sharedAt = sharedAt
    }
}

/// File-based hand-off queue between the sandboxed Share Extension and the Cairn app.
/// Each shared URL is written to a temporary file and atomically moved to a `.json` file
/// so the reader never observes a partial write.
public struct ShareInbox: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    @discardableResult
    public func enqueue(_ url: URL, id: UUID = UUID(), sharedAt: Date = Date()) throws -> URL {
        guard Self.isHTTPURL(url) else {
            throw MetadataError.invalidURL(url.absoluteString)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let payload = SharedLinkPayload(id: id, url: url, sharedAt: sharedAt)
        let millis = Int64((sharedAt.timeIntervalSince1970 * 1000).rounded())
        let stem = "\(millis)-\(id.uuidString.lowercased())"
        let tempURL = directory.appendingPathComponent("\(stem).tmp")
        let finalURL = directory.appendingPathComponent("\(stem).json")

        let data = try JSONEncoder().encode(payload)
        try data.write(to: tempURL, options: .atomic)
        try fm.moveItem(at: tempURL, to: finalURL)
        return finalURL
    }

    public func drain() -> [SharedLinkPayload] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let jsonFiles = entries
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var records: [(filename: String, payload: SharedLinkPayload)] = []
        let decoder = JSONDecoder()

        for file in jsonFiles {
            if let data = try? Data(contentsOf: file),
               let payload = try? decoder.decode(SharedLinkPayload.self, from: data),
               Self.isHTTPURL(payload.url) {
                records.append((filename: file.lastPathComponent, payload: payload))
            }
            try? fm.removeItem(at: file)
        }

        records.sort {
            if $0.payload.sharedAt != $1.payload.sharedAt {
                return $0.payload.sharedAt < $1.payload.sharedAt
            }
            return $0.filename < $1.filename
        }

        var seenIDs = Set<UUID>()
        var result: [SharedLinkPayload] = []
        result.reserveCapacity(records.count)
        for record in records where seenIDs.insert(record.payload.id).inserted {
            result.append(record.payload)
        }

        return result
    }

    public static func isHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }

    public static func firstHTTPURL(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range)
            .compactMap(\.url)
            .first { isHTTPURL($0) }
    }
}
