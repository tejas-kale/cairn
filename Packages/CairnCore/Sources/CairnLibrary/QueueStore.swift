import Foundation
import CairnModel

/// Reads and writes `<library>/Queue.yaml`.
public struct QueueStore: Sendable {
    public let fileURL: URL

    public init(libraryRoot: URL) {
        self.fileURL = libraryRoot.appendingPathComponent("Queue.yaml")
    }

    public func ensureExists(fileManager fm: FileManager = .default) throws {
        guard !fm.fileExists(atPath: fileURL.path) else { return }
        try save([])
    }

    public func load(fileManager fm: FileManager = .default) throws -> [UUID] {
        guard fm.fileExists(atPath: fileURL.path) else { return [] }
        let text = try CoordinatedFile.readString(fileURL)
        return try QueueCodec.decode(text)
    }

    public func save(_ ids: [UUID]) throws {
        try CoordinatedFile.write(QueueCodec.encode(ids), to: fileURL)
    }

    public func append(_ id: UUID, atTop: Bool = false, fileManager fm: FileManager = .default) throws {
        try insert(id, at: atTop ? 0 : .max, fileManager: fm)
    }

    public func insert(_ id: UUID, at index: Int, fileManager fm: FileManager = .default) throws {
        try ensureExists(fileManager: fm)
        try CoordinatedFile.update(fileURL) { current in
            var ids = try QueueCodec.decode(current)
            ids.removeAll { $0 == id }
            let clamped = min(max(0, index), ids.count)
            ids.insert(id, at: clamped)
            return QueueCodec.encode(ids)
        }
    }

    public func remove(_ id: UUID, fileManager fm: FileManager = .default) throws {
        guard fm.fileExists(atPath: fileURL.path) else { return }
        try CoordinatedFile.update(fileURL) { current in
            var ids = try QueueCodec.decode(current)
            let before = ids.count
            ids.removeAll { $0 == id }
            guard ids.count != before else { return current }
            return QueueCodec.encode(ids)
        }
    }
}
