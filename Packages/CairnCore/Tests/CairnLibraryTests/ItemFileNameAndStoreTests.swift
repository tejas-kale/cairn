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
}
