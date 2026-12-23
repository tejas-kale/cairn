import XCTest
@testable import CairnLibrary
@testable import CairnModel

final class DuplicateAddTests: XCTestCase {
    private func makeStore() throws -> LibraryStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-test-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return LibraryStore(root: root)
    }

    func testAddingADuplicateThrowsAndWritesNothing() throws {
        let store = try makeStore()
        let first = Item(type: .film, title: "Past Lives", year: 2023)
        try store.addItem(ItemDocument(item: first))

        XCTAssertThrowsError(try store.addItem(ItemDocument(item: Item(type: .film, title: "past lives", year: 2023)))) { error in
            XCTAssertEqual(error as? DuplicateItemError, DuplicateItemError(existingID: first.id, title: "past lives"))
        }

        let snapshot = try store.loadAll()
        XCTAssertEqual(snapshot.items.map(\.id), [first.id])
        XCTAssertEqual(snapshot.queueOrder, [first.id])
    }

    func testAGivenIndexIsUsedInsteadOfReadingTheLibrary() throws {
        let store = try makeStore()
        let known = Item(type: .film, title: "Heat", year: 1995)
        let index = DuplicateIndex(items: [known])
        XCTAssertThrowsError(try store.addItem(
            ItemDocument(item: Item(type: .film, title: "Heat", year: 1995)),
            duplicates: .check(index)
        ))
    }

    func testImportsCanAddItemsTheyHaveAlreadyCompared() throws {
        let store = try makeStore()
        try store.addItem(ItemDocument(item: Item(type: .book, title: "Dune", year: 1965)))
        try store.addItem(ItemDocument(item: Item(type: .book, title: "Dune", year: 1965)), duplicates: .allow)
        XCTAssertEqual(try store.loadAll().items.count, 2)
    }

    func testConflictMergeKeepsSummaryAndTheNewerGenres() {
        let id = UUID()
        let older = Item(id: id, type: .film, title: "Heat", summary: "A heist.", genres: ["Crime", "Drama"])
        let newer = Item(id: id, type: .film, title: "Heat", genres: ["Crime"])
        let merged = ItemMerger.merge([
            ItemVersion(document: ItemDocument(item: older), modificationDate: Date(timeIntervalSince1970: 1)),
            ItemVersion(document: ItemDocument(item: newer), modificationDate: Date(timeIntervalSince1970: 2)),
        ])
        XCTAssertEqual(merged.item.summary, "A heist.")
        XCTAssertEqual(merged.item.genres, ["Crime"])
    }

    func testUpdatingTheLatestFileKeepsNotesAndFieldsChangedSinceItWasLoaded() throws {
        let store = try makeStore()
        let stale = try store.addItem(ItemDocument(item: Item(type: .film, title: "Heat", ids: ["tmdb": "949"]), body: "Old"))
        var edited = stale.document
        edited.item.tags = ["rewatch"]
        edited.body = "New notes"
        try store.updateItem(edited, at: stale.url)

        let updated = try XCTUnwrap(store.updateLatest(stale) { $0.summary = "A heist." })

        XCTAssertEqual(updated.document.body, "New notes")
        let onDisk = try XCTUnwrap(store.loadAll().items.first)
        XCTAssertEqual(onDisk.document, updated.document)
        XCTAssertEqual(onDisk.item.tags, ["rewatch"])
        XCTAssertEqual(onDisk.item.summary, "A heist.")
    }

    func testUpdatingTheLatestFileDoesNothingWhenTheMatchOrItemChanged() throws {
        let store = try makeStore()
        let stale = try store.addItem(ItemDocument(item: Item(type: .film, title: "Heat", ids: ["tmdb": "949"])))
        var rematched = stale.document
        rematched.item.ids = ["tmdb": "1"]
        try store.updateItem(rematched, at: stale.url)
        XCTAssertNil(try store.updateLatest(stale) { $0.summary = "Wrong" })
        XCTAssertNil(try store.loadAll().items.first?.item.summary)

        try store.updateItem(ItemDocument(item: Item(type: .film, title: "Other", ids: ["tmdb": "949"])), at: stale.url)
        XCTAssertNil(try store.updateLatest(stale) { $0.summary = "Wrong" })
    }
}
