import XCTest
@testable import CairnLibrary
@testable import CairnModel

final class LibraryWatcherTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-watcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testExternalEditInSubfolderTriggersOnChangeAndReloadPicksUpChanges() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let addedDate = CalendarDate(year: 2026, month: 11, day: 24)
        let book = Item(type: .book, title: "Dune", creator: "Frank Herbert", year: 1965, added: addedDate)
        let stored = try store.addItem(ItemDocument(item: book, body: ""))

        let changed = expectation(description: "LibraryWatcher fires on external edit")
        changed.assertForOverFulfill = false
        let watcher = LibraryWatcher(location: .fixed(root), latency: 0.1) {
            changed.fulfill()
        }
        defer { watcher.stop() }

        // Give FSEvents a brief moment to attach before modifying the file externally
        Thread.sleep(forTimeInterval: 0.2)

        var editedDoc = stored.document
        editedDoc.item.creator = "F. Herbert"
        editedDoc.body = "\nEdited in external text editor.\n"
        try FrontmatterCodec.encode(editedDoc).write(to: stored.url, atomically: true, encoding: .utf8)

        wait(for: [changed], timeout: 5.0)

        let reloaded = try store.loadAll()
        let reloadedBook = try XCTUnwrap(reloaded.items.first { $0.id == book.id })
        XCTAssertEqual(reloadedBook.item.creator, "F. Herbert")
        XCTAssertEqual(reloadedBook.document.body, "\nEdited in external text editor.\n")
    }
}
