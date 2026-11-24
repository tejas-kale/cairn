import XCTest
@testable import CairnLibrary
@testable import CairnModel

final class ItemDeleterTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-deleter-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testDeleteMovesFileToTrashAndRemovesIDFromQueue() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let added = CalendarDate(year: 2026, month: 11, day: 24)
        let first = try store.addItem(ItemDocument(item: Item(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            type: .book,
            title: "Dune",
            year: 1965,
            added: added
        )))
        let second = try store.addItem(ItemDocument(item: Item(
            id: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            type: .film,
            title: "Heat",
            year: 1995,
            added: added
        )))

        let deleter = ItemDeleter(libraryStore: store)
        let record = try deleter.delete(first)
        if let trashedURL = record.trashedURL {
            addTeardownBlock { try? FileManager.default.removeItem(at: trashedURL) }
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertNotNil(record.trashedURL)
        if let trashedURL = record.trashedURL {
            XCTAssertTrue(FileManager.default.fileExists(atPath: trashedURL.path))
        }
        XCTAssertEqual(record.originalQueueIndex, 0)

        let queueIDs = try store.queueStore.load()
        XCTAssertEqual(queueIDs, [second.id])
    }

    func testDeleteAddsExternalIDsToIgnoredIDsWithoutDuplication() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        var config = try store.configStore.load()
        config.ignoredIDs = [
            "goodreads": ["111", "234225"],
            "imdb": ["tt9999"],
        ]
        try store.configStore.save(config)

        let book = try store.addItem(ItemDocument(item: Item(
            type: .book,
            title: "Dune",
            year: 1965,
            ids: [
                "goodreads": "234225",
                "isbn13": "9780441013593",
                "open_library": "OL893415W",
            ],
            added: CalendarDate(year: 2026, month: 11, day: 24)
        )))

        let deleter = ItemDeleter(libraryStore: store)
        let record = try deleter.delete(book)
        if let trashedURL = record.trashedURL {
            addTeardownBlock { try? FileManager.default.removeItem(at: trashedURL) }
        }

        let reloadedConfig = try store.configStore.load()
        XCTAssertEqual(reloadedConfig.ignoredIDs["goodreads"], ["111", "234225"])
        XCTAssertEqual(reloadedConfig.ignoredIDs["imdb"], ["tt9999"])
        XCTAssertEqual(reloadedConfig.ignoredIDs["isbn13"], ["9780441013593"])
        XCTAssertEqual(reloadedConfig.ignoredIDs["open_library"], ["OL893415W"])
        XCTAssertEqual(record.addedIgnoredIDs, [
            "isbn13": ["9780441013593"],
            "open_library": ["OL893415W"],
        ])
    }

    func testRestoreRestoresItemFileQueuePositionAndOnlyNewlyAddedIgnoredIDs() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        var config = try store.configStore.load()
        config.ignoredIDs = [
            "goodreads": ["existing-1", "234225"],
            "tmdb": ["999"],
        ]
        try store.configStore.save(config)

        let added = CalendarDate(year: 2026, month: 11, day: 24)
        let first = try store.addItem(ItemDocument(item: Item(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            type: .film,
            title: "Heat",
            year: 1995,
            added: added
        )))
        let middle = try store.addItem(ItemDocument(
            item: Item(
                id: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
                type: .book,
                title: "Dune",
                creator: "Frank Herbert",
                year: 1965,
                ids: [
                    "goodreads": "234225",
                    "isbn13": "9780441013593",
                    "open_library": "OL893415W",
                ],
                added: added,
                extraFrontmatter: ["custom_key: keep me"]
            ),
            body: "My exact notes\n\nSecond paragraph."
        ))
        let last = try store.addItem(ItemDocument(item: Item(
            id: UUID(uuidString: "33333333-3333-4333-8333-333333333333")!,
            type: .album,
            title: "Blue Train",
            year: 1957,
            added: added
        )))

        let deleter = ItemDeleter(libraryStore: store)
        let record = try deleter.delete(middle)
        if let trashedURL = record.trashedURL {
            addTeardownBlock { try? FileManager.default.removeItem(at: trashedURL) }
        }

        let restored = try deleter.restore(record)

        XCTAssertEqual(restored.url, middle.url)
        XCTAssertEqual(restored.document, middle.document)
        XCTAssertTrue(FileManager.default.fileExists(atPath: middle.url.path))
        if let trashedURL = record.trashedURL {
            XCTAssertFalse(FileManager.default.fileExists(atPath: trashedURL.path))
        }

        let queueIDs = try store.queueStore.load()
        XCTAssertEqual(queueIDs, [first.id, middle.id, last.id])

        let reloadedConfig = try store.configStore.load()
        XCTAssertEqual(reloadedConfig.ignoredIDs, [
            "goodreads": ["existing-1", "234225"],
            "tmdb": ["999"],
        ])

        let snapshot = try store.loadAll()
        let reloadedMiddle = try XCTUnwrap(snapshot.items.first { $0.id == middle.id })
        XCTAssertEqual(reloadedMiddle.document, middle.document)
    }

    func testClearIgnoredIDsClearsConfigAndPreservesOtherSettings() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        var config = try store.configStore.load()
        config.pace.pagesPerDay = 45
        config.ignoredIDs = [
            "goodreads": ["234225", "999"],
            "imdb": ["tt0113277"],
        ]
        try store.configStore.save(config)
        XCTAssertEqual(config.ignoredIDCount, 3)

        let deleter = ItemDeleter(libraryStore: store)
        try deleter.clearIgnoredIDs()

        let reloaded = try store.configStore.load()
        XCTAssertEqual(reloaded.ignoredIDs, [:])
        XCTAssertEqual(reloaded.ignoredIDCount, 0)
        XCTAssertEqual(reloaded.pace.pagesPerDay, 45)
    }

    func testRestoreFallsBackToPreservedDocumentWhenTrashedFileMissing() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let item = try store.addItem(ItemDocument(
            item: Item(
                type: .podcast,
                title: "In Our Time",
                ids: ["feed_url": "https://example.com/feed.xml"],
                added: CalendarDate(year: 2026, month: 11, day: 24)
            ),
            body: "BBC Radio 4"
        ))

        let deleter = ItemDeleter(libraryStore: store)
        let record = try deleter.delete(item)
        if let trashedURL = record.trashedURL {
            try FileManager.default.removeItem(at: trashedURL)
        }

        let restored = try deleter.restore(record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))
        XCTAssertEqual(restored.document, item.document)

        let snapshot = try store.loadAll()
        XCTAssertEqual(snapshot.items.count, 1)
        XCTAssertEqual(snapshot.items.first?.document, item.document)
    }
}
