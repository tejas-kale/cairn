import XCTest
@testable import CairnLibrary
@testable import CairnModel

final class ItemFileNameAndStoreTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testFileNameWithAndWithoutYearAndSanitization() throws {
        let dir = try makeTempDir()
        let bookWithYear = Item(type: .book, title: "Dune", creator: "Frank Herbert", year: 1965)
        XCTAssertEqual(ItemFileName.make(for: bookWithYear, in: dir), "Dune (1965).md")

        let courseNoYear = Item(type: .course, title: "CS50: Intro / Part 1", creator: "David Malan")
        XCTAssertEqual(ItemFileName.make(for: courseNoYear, in: dir), "CS50 - Intro - Part 1.md")
    }

    func testFileNameClashResolutionUsesCreatorThenNumericSuffix() throws {
        let dir = try makeTempDir()
        let first = Item(type: .book, title: "Dune", creator: "Frank Herbert", year: 1965)
        let name1 = ItemFileName.make(for: first, in: dir)
        XCTAssertEqual(name1, "Dune (1965).md")
        try Data("x".utf8).write(to: dir.appendingPathComponent(name1))

        let secondSameTitleYearDiffCreator = Item(type: .book, title: "Dune", creator: "Other Author", year: 1965)
        let name2 = ItemFileName.make(for: secondSameTitleYearDiffCreator, in: dir)
        XCTAssertEqual(name2, "Dune (1965, Other Author).md")
        try Data("x".utf8).write(to: dir.appendingPathComponent(name2))

        let thirdSameAll = Item(type: .book, title: "Dune", creator: "Other Author", year: 1965)
        let name3 = ItemFileName.make(for: thirdSameAll, in: dir)
        XCTAssertEqual(name3, "Dune (1965, Other Author) 2.md")
        try Data("x".utf8).write(to: dir.appendingPathComponent(name3))

        let fourthNoCreator = Item(type: .book, title: "Dune", year: 1965)
        let name4 = ItemFileName.make(for: fourthNoCreator, in: dir)
        XCTAssertEqual(name4, "Dune (1965) 2.md")

        // Clash without year uses creator
        let noYear1 = Item(type: .film, title: "Solaris", creator: "Tarkovsky")
        let nyName1 = ItemFileName.make(for: noYear1, in: dir)
        XCTAssertEqual(nyName1, "Solaris.md")
        try Data("x".utf8).write(to: dir.appendingPathComponent(nyName1))

        let noYear2 = Item(type: .film, title: "Solaris", creator: "Soderbergh")
        XCTAssertEqual(ItemFileName.make(for: noYear2, in: dir), "Solaris (Soderbergh).md")
    }

    func testAddUpdateAndLoadAllPreservesFileNameIdentityAndQueueOrder() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let addedDate = CalendarDate(year: 2026, month: 11, day: 24)
        let book = Item(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            year: 1965,
            added: addedDate
        )
        let film = Item(
            id: UUID(uuidString: "22222222-2222-4222-8222-222222222222")!,
            type: .film,
            title: "Heat",
            creator: "Michael Mann",
            year: 1995,
            added: addedDate
        )

        let storedBook = try store.addItem(ItemDocument(item: book, body: "Must read."))
        let storedFilm = try store.addItem(ItemDocument(item: film, body: ""), queuePosition: .top)

        XCTAssertEqual(storedBook.relativePath, "Books/Dune (1965).md")
        XCTAssertEqual(storedFilm.relativePath, "Films/Heat (1995).md")

        // Mutate title and year on storedBook; updateItem must keep the exact same file path!
        var updatedDoc = storedBook.document
        updatedDoc.item.title = "Dune: Revised Title"
        updatedDoc.item.year = 1966
        try store.updateItem(updatedDoc, at: storedBook.url)

        XCTAssertTrue(FileManager.default.fileExists(atPath: storedBook.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Books/Dune - Revised Title (1966).md").path))

        // Drop a conflict backup file in Books/; loadAll must ignore it.
        let conflictURL = root.appendingPathComponent("Books/Dune (1965) (conflict 2026-11-24 12-00-00).md")
        try FrontmatterCodec.encode(storedBook.document).write(to: conflictURL, atomically: true, encoding: .utf8)

        let snapshot = try store.loadAll()
        XCTAssertEqual(snapshot.items.count, 2)
        XCTAssertEqual(snapshot.queuedItems.map(\.item.id), [film.id, book.id])
        let reloadedBook = try XCTUnwrap(snapshot.items.first { $0.item.id == book.id })
        XCTAssertEqual(reloadedBook.url.standardizedFileURL, storedBook.url.standardizedFileURL)
        XCTAssertEqual(reloadedBook.item.title, "Dune: Revised Title")
        XCTAssertEqual(reloadedBook.document.body, "Must read.")
    }

    func testSnapshotNowItemsFiltersInProgressAndPausedWithInProgressFirst() {
        let added = CalendarDate(year: 2026, month: 11, day: 24)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dummy.md")
        func stored(_ item: Item) -> StoredItem {
            StoredItem(document: ItemDocument(item: item, body: ""), url: url, relativePath: "Books/x.md")
        }

        let queued = stored(Item(type: .book, title: "Queued", added: added))
        let paused = stored(Item(type: .book, title: "Paused", added: added, attempts: [Attempt(start: .day(added), paused: true)]))
        let active = stored(Item(type: .film, title: "Active", added: added, attempts: [Attempt(start: .day(added))]))
        let done = stored(Item(type: .film, title: "Done", added: added, attempts: [Attempt(start: .day(added), end: .day(added), outcome: .finished)]))
        let dropped = stored(Item(type: .series, title: "Dropped", added: added, attempts: [Attempt(start: .day(added), end: .day(added), outcome: .dropped)]))

        let snapshot = LibrarySnapshot(items: [queued, paused, active, done, dropped], queueOrder: [queued.id], config: .default)
        XCTAssertEqual(snapshot.nowItems.map(\.item.title), ["Active", "Paused"])
    }

    func testMutateItemPreservesBodyAndRemovesFromQueueWhenStarted() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let book = Item(type: .book, title: "Dune", creator: "Frank Herbert", year: 1965, added: CalendarDate(year: 2026, month: 11, day: 24))
        let stored = try store.addItem(ItemDocument(item: book, body: "\nKeep this body untouched.\n"))

        let updated = try store.mutateItem(stored) { item in
            try item.startAttempt(on: CalendarDate(year: 2026, month: 11, day: 24), format: .paper)
        }

        XCTAssertEqual(updated.item.status, .inProgress)
        XCTAssertEqual(updated.document.body, "\nKeep this body untouched.\n")

        let snapshot = try store.loadAll()
        XCTAssertEqual(snapshot.queuedItems, [])
        XCTAssertEqual(snapshot.nowItems.map(\.id), [book.id])
        XCTAssertEqual(snapshot.queueOrder, [])
    }

    func testAddItemAtNextPositionAndRequeueAtTopNextBottom() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let added = CalendarDate(year: 2026, month: 11, day: 24)
        let first = Item(type: .book, title: "First", added: added)
        let last = Item(type: .film, title: "Last", added: added)
        let nextItem = Item(type: .series, title: "Next Up", added: added)

        // Adding with .next on empty queue places it first
        let storedFirst = try store.addItem(ItemDocument(item: first, body: ""), queuePosition: .next)
        _ = try store.addItem(ItemDocument(item: last, body: ""), queuePosition: .bottom)
        _ = try store.addItem(ItemDocument(item: nextItem, body: ""), queuePosition: .next)

        var queueIDs = try store.queueStore.load()
        XCTAssertEqual(queueIDs, [first.id, nextItem.id, last.id])

        // Starting storedFirst removes it from Queue.yaml
        let started = try store.mutateItem(storedFirst) { item in
            try item.startAttempt(on: added, format: .paper)
        }
        queueIDs = try store.queueStore.load()
        XCTAssertEqual(queueIDs, [nextItem.id, last.id])

        // Finish and queue again at .next
        let finished = try store.mutateItem(started) { item in
            try item.finish(on: .day(added))
        }
        let requeued = try store.mutateItem(finished) { item in
            try item.queueAgain()
        }
        try store.queueStore.insert(requeued.id, at: 1)
        queueIDs = try store.queueStore.load()
        XCTAssertEqual(queueIDs, [nextItem.id, first.id, last.id])
    }
}
