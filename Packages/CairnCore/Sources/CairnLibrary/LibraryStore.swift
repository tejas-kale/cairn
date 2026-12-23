import Foundation
import CairnModel

public enum QueuePosition: Sendable {
    case top
    case next
    case bottom
}

/// An item paired with its on-disk URL and library-relative path.
public struct StoredItem: Identifiable, Hashable, Sendable {
    public var document: ItemDocument
    public var url: URL
    public var relativePath: String

    public var id: UUID { document.item.id }
    public var item: Item { document.item }

    public init(document: ItemDocument, url: URL, relativePath: String) {
        self.document = document
        self.url = url
        self.relativePath = relativePath
    }
}

public struct LibraryLoadError: Error, Equatable, Sendable {
    public var url: URL
    public var description: String

    public init(url: URL, description: String) {
        self.url = url
        self.description = description
    }
}

public struct LibrarySnapshot: Equatable, Sendable {
    public var items: [StoredItem]
    public var queueOrder: [UUID]
    public var config: CairnConfig
    public var parseErrors: [LibraryLoadError]

    public init(
        items: [StoredItem],
        queueOrder: [UUID],
        config: CairnConfig,
        parseErrors: [LibraryLoadError] = []
    ) {
        self.items = items
        self.queueOrder = queueOrder
        self.config = config
        self.parseErrors = parseErrors
    }

    /// All items whose derived status is `.queued`, ordered by `Queue.yaml` with any remaining queued items at the end.
    public var queuedItems: [StoredItem] {
        let queued = items.filter { $0.item.status == .queued }
        let byID = Dictionary(queued.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>()
        var ordered: [StoredItem] = []
        for id in queueOrder {
            if let entry = byID[id], seen.insert(id).inserted {
                ordered.append(entry)
            }
        }
        let remainder = queued
            .filter { !seen.contains($0.id) }
            .sorted { ($0.item.added, $0.item.title) < ($1.item.added, $1.item.title) }
        ordered.append(contentsOf: remainder)
        return ordered
    }

    /// All items currently in progress or paused (in-progress first, then paused, sorted by title).
    public var nowItems: [StoredItem] {
        items
            .filter { $0.item.status == .inProgress || $0.item.status == .paused }
            .sorted { lhs, rhs in
                if lhs.item.status != rhs.item.status {
                    return lhs.item.status == .inProgress
                }
                return lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title) == .orderedAscending
            }
    }
}

/// Thrown when a new item is the same work as one already in the library.
public struct DuplicateItemError: Error, Equatable, LocalizedError, Sendable {
    public var existingID: UUID
    public var title: String

    public init(existingID: UUID, title: String) {
        self.existingID = existingID
        self.title = title
    }

    public var errorDescription: String? {
        "\(title) is already in your library."
    }
}

/// How `LibraryStore.addItem` guards against adding a work twice.
public enum DuplicateCheck: Sendable {
    /// Reads the library from disk and compares.
    case library
    /// Compares with items the caller already has loaded.
    case check(DuplicateIndex)
    /// Adds without comparing. For imports, which match rows to existing items themselves.
    case allow
}

/// Manages Cairn's on-disk library folder (`Books/`, `Films/`, ..., `Imports/`, `Cairn.yaml`, `Queue.yaml`).
public struct LibraryStore: Sendable {
    public let root: URL
    public let configStore: ConfigStore
    public let queueStore: QueueStore

    public init(root: URL) {
        self.root = root
        self.configStore = ConfigStore(libraryRoot: root)
        self.queueStore = QueueStore(libraryRoot: root)
    }

    /// Creates the library root, type subfolders, `Imports/`, `Cairn.yaml`, and `Queue.yaml` if missing.
    public func initializeIfNeeded(fileManager fm: FileManager = .default) throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for type in ItemType.allCases {
            let folder = root.appendingPathComponent(type.folderName, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let imports = root.appendingPathComponent("Imports", isDirectory: true)
        try fm.createDirectory(at: imports, withIntermediateDirectories: true)
        try configStore.ensureExists(fileManager: fm)
        try queueStore.ensureExists(fileManager: fm)
    }

    /// Writes a new item into its type subfolder using an immutable filename and enqueues it if queued.
    /// Throws `DuplicateItemError`, writing nothing, when the work is already in the library.
    @discardableResult
    public func addItem(
        _ document: ItemDocument,
        queuePosition: QueuePosition = .bottom,
        duplicates: DuplicateCheck = .library,
        fileManager fm: FileManager = .default
    ) throws -> StoredItem {
        try initializeIfNeeded(fileManager: fm)
        let index: DuplicateIndex? = switch duplicates {
        case .library: DuplicateIndex(items: try loadAll(fileManager: fm).items.map(\.item))
        case .check(let index): index
        case .allow: nil
        }
        if let existingID = index?.existingID(for: document.item) {
            throw DuplicateItemError(existingID: existingID, title: document.item.title)
        }
        let folder = root.appendingPathComponent(document.item.type.folderName, isDirectory: true)
        let fileName = ItemFileName.make(for: document.item, in: folder, fileManager: fm)
        let url = folder.appendingPathComponent(fileName)
        try CoordinatedFile.write(FrontmatterCodec.encode(document), to: url)

        if document.item.status == .queued {
            switch queuePosition {
            case .top:
                try queueStore.append(document.item.id, atTop: true, fileManager: fm)
            case .next:
                try queueStore.insert(document.item.id, at: 1, fileManager: fm)
            case .bottom:
                try queueStore.append(document.item.id, atTop: false, fileManager: fm)
            }
        }

        let relPath = "\(document.item.type.folderName)/\(fileName)"
        return StoredItem(document: document, url: url, relativePath: relPath)
    }

    /// Updates an existing item at its fixed `url` without ever renaming the file.
    public func updateItem(_ document: ItemDocument, at url: URL) throws {
        try CoordinatedFile.write(FrontmatterCodec.encode(document), to: url)
    }

    /// Changes an item starting from its file as it is now, in one coordinated read and write, so notes or fields
    /// edited since `stored` was loaded are kept. Returns the item as it now stands, or nil, writing nothing,
    /// when the file holds another item or its match changed.
    public func updateLatest(_ stored: StoredItem, transform: (inout Item) -> Void) throws -> StoredItem? {
        var result: StoredItem?
        try CoordinatedFile.update(stored.url) { text in
            var document = try FrontmatterCodec.decode(text)
            let before = document.item
            guard before.id == stored.id, before.type == stored.item.type,
                  before.ids == stored.item.ids, before.link == stored.item.link else { return nil }
            transform(&document.item)
            result = StoredItem(document: document, url: stored.url, relativePath: stored.relativePath)
            return document.item == before ? nil : FrontmatterCodec.encode(document)
        }
        return result
    }

    /// Applies an in-place item mutation, saves the document while preserving its Markdown body verbatim,
    /// and removes the item from `Queue.yaml` if it is no longer queued.
    @discardableResult
    public func mutateItem(
        _ stored: StoredItem,
        fileManager fm: FileManager = .default,
        transform: (inout Item) throws -> Void
    ) throws -> StoredItem {
        var doc = stored.document
        try transform(&doc.item)
        try updateItem(doc, at: stored.url)
        if doc.item.status != .queued {
            try queueStore.remove(doc.item.id, fileManager: fm)
        }
        return StoredItem(document: doc, url: stored.url, relativePath: stored.relativePath)
    }

    /// Loads `Cairn.yaml`, `Queue.yaml`, and every item `.md` file across all type subfolders.
    public func loadAll(fileManager fm: FileManager = .default) throws -> LibrarySnapshot {
        let config = (try? configStore.load(fileManager: fm)) ?? .default
        let queueOrder = (try? queueStore.load(fileManager: fm)) ?? []

        var items: [StoredItem] = []
        var seenIDs = Set<UUID>()
        var errors: [LibraryLoadError] = []

        for type in ItemType.allCases {
            let folder = root.appendingPathComponent(type.folderName, isDirectory: true)
            guard let urls = try? fm.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard url.pathExtension.lowercased() == "md",
                      !ItemFileName.isConflictBackup(url) else {
                    continue
                }
                do {
                    let text = try CoordinatedFile.readString(url)
                    let doc = try FrontmatterCodec.decode(text)
                    if seenIDs.insert(doc.item.id).inserted {
                        let rel = "\(type.folderName)/\(url.lastPathComponent)"
                        items.append(StoredItem(document: doc, url: url, relativePath: rel))
                    }
                } catch {
                    errors.append(LibraryLoadError(url: url, description: error.localizedDescription))
                }
            }
        }

        return LibrarySnapshot(items: items, queueOrder: queueOrder, config: config, parseErrors: errors)
    }
}
