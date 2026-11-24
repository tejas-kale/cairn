import Foundation
import CairnModel

/// Snapshot of a deleted item and library changes needed to undo the deletion.
public struct DeletedItemUndoRecord: Equatable, Sendable {
    public var document: ItemDocument
    public var originalURL: URL
    public var relativePath: String
    public var trashedURL: URL?
    public var originalQueueIndex: Int?
    public var addedIgnoredIDs: [String: [String]]

    public init(
        document: ItemDocument,
        originalURL: URL,
        relativePath: String,
        trashedURL: URL?,
        originalQueueIndex: Int?,
        addedIgnoredIDs: [String: [String]]
    ) {
        self.document = document
        self.originalURL = originalURL
        self.relativePath = relativePath
        self.trashedURL = trashedURL
        self.originalQueueIndex = originalQueueIndex
        self.addedIgnoredIDs = addedIgnoredIDs
    }
}

/// Deletes items to the macOS Trash, updates `Queue.yaml` and `Cairn.yaml`, and supports undo restoration.
public struct ItemDeleter: Sendable {
    public let libraryStore: LibraryStore

    public init(libraryStore: LibraryStore) {
        self.libraryStore = libraryStore
    }

    public init(root: URL) {
        self.libraryStore = LibraryStore(root: root)
    }

    /// Moves the item file to Trash and removes its ID from `Queue.yaml`.
    public func delete(_ storedItem: StoredItem, fileManager fm: FileManager = .default) throws -> DeletedItemUndoRecord {
        let trashedURL = try CoordinatedFile.trash(storedItem.url, fileManager: fm)

        var originalQueueIndex: Int?
        if fm.fileExists(atPath: libraryStore.queueStore.fileURL.path) {
            try CoordinatedFile.update(libraryStore.queueStore.fileURL) { current in
                var ids = try QueueCodec.decode(current)
                originalQueueIndex = ids.firstIndex(of: storedItem.id)
                ids.removeAll { $0 == storedItem.id }
                return QueueCodec.encode(ids)
            }
        }

        var addedIgnoredIDs: [String: [String]] = [:]
        let nonEmptyIDs = storedItem.item.ids.filter { !$0.key.isEmpty && !$0.value.isEmpty }
        if !nonEmptyIDs.isEmpty {
            try libraryStore.configStore.ensureExists(fileManager: fm)
            try CoordinatedFile.update(libraryStore.configStore.fileURL) { current in
                var config = try CairnConfigCodec.decode(current)
                addedIgnoredIDs = config.addIgnoredIDs(nonEmptyIDs)
                return CairnConfigCodec.encode(config)
            }
        }

        return DeletedItemUndoRecord(
            document: storedItem.document,
            originalURL: storedItem.url,
            relativePath: storedItem.relativePath,
            trashedURL: trashedURL,
            originalQueueIndex: originalQueueIndex,
            addedIgnoredIDs: addedIgnoredIDs
        )
    }

    /// Restores a deleted item from Trash (or its preserved document), its queue position, and removes newly added ignored IDs.
    @discardableResult
    public func restore(_ record: DeletedItemUndoRecord, fileManager fm: FileManager = .default) throws -> StoredItem {
        let parentDir = record.originalURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var restoredFromTrash = false
        if let trashedURL = record.trashedURL,
           fm.fileExists(atPath: trashedURL.path),
           !fm.fileExists(atPath: record.originalURL.path) {
            do {
                try CoordinatedFile.move(trashedURL, to: record.originalURL, fileManager: fm)
                restoredFromTrash = true
            } catch {
                restoredFromTrash = false
            }
        }
        if !restoredFromTrash {
            try CoordinatedFile.write(FrontmatterCodec.encode(record.document), to: record.originalURL)
        }

        if let originalIndex = record.originalQueueIndex {
            try libraryStore.queueStore.ensureExists(fileManager: fm)
            try CoordinatedFile.update(libraryStore.queueStore.fileURL) { current in
                var ids = try QueueCodec.decode(current)
                ids.removeAll { $0 == record.document.item.id }
                let clampedIndex = min(max(0, originalIndex), ids.count)
                ids.insert(record.document.item.id, at: clampedIndex)
                return QueueCodec.encode(ids)
            }
        }

        if !record.addedIgnoredIDs.isEmpty, fm.fileExists(atPath: libraryStore.configStore.fileURL.path) {
            try CoordinatedFile.update(libraryStore.configStore.fileURL) { current in
                var config = try CairnConfigCodec.decode(current)
                config.removeIgnoredIDs(record.addedIgnoredIDs)
                return CairnConfigCodec.encode(config)
            }
        }

        return StoredItem(
            document: record.document,
            url: record.originalURL,
            relativePath: record.relativePath
        )
    }

    /// Clears all entries from `ignored_ids` in `Cairn.yaml` while preserving all other settings.
    public func clearIgnoredIDs(fileManager fm: FileManager = .default) throws {
        guard fm.fileExists(atPath: libraryStore.configStore.fileURL.path) else { return }
        try CoordinatedFile.update(libraryStore.configStore.fileURL) { current in
            var config = try CairnConfigCodec.decode(current)
            guard !config.ignoredIDs.isEmpty else { return nil }
            config.ignoredIDs = [:]
            return CairnConfigCodec.encode(config)
        }
    }
}
