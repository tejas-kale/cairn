import XCTest
@testable import CairnLibrary
@testable import CairnModel

final class NowListRowTests: XCTestCase {
    private let added = CalendarDate(year: 2026, month: 12, day: 1)

    func testReadOnlyLoadListsInProgressAndPausedItemsWithTypeFormatAndProgress() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-now-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let book = Item(
            type: .book,
            title: "The Brothers Karamazov",
            creator: "Fyodor Dostoevsky",
            year: 1880,
            length: ItemLength(value: 796, unit: .pages),
            added: added,
            attempts: [Attempt(
                start: .day(added),
                format: .paper,
                progress: .page(312)
            )]
        )
        let film = Item(
            type: .film,
            title: "Heat",
            added: added,
            attempts: [Attempt(start: .day(added))]
        )
        let paused = Item(
            type: .series,
            title: "The Expanse",
            added: added,
            attempts: [Attempt(
                start: .day(added),
                paused: true,
                progress: .seasonEpisode(season: 1, episode: 3)
            )]
        )
        let queued = Item(type: .book, title: "Queued", added: added, queued: true)
        let done = Item(
            type: .album,
            title: "Done",
            added: added,
            attempts: [Attempt(start: .day(added), end: .day(added), outcome: .finished)]
        )

        for item in [book, film, paused, queued, done] {
            _ = try store.addItem(ItemDocument(item: item, body: ""))
        }

        let snapshot = try store.loadAll()

        XCTAssertEqual(snapshot.inProgressRows.map(\.title), ["Heat", "The Brothers Karamazov"])
        XCTAssertEqual(snapshot.pausedRows.map(\.title), ["The Expanse"])

        let heat = try XCTUnwrap(snapshot.inProgressRows.first)
        XCTAssertEqual(heat.detail, "Film")
        XCTAssertNil(heat.fractionComplete)

        let karamazov = try XCTUnwrap(snapshot.inProgressRows.last)
        XCTAssertEqual(karamazov.typeName, "Book")
        XCTAssertEqual(karamazov.formatName, "Paper")
        XCTAssertEqual(karamazov.progressText, "Page 312")
        XCTAssertEqual(karamazov.detail, "Book · Paper · Page 312")
        XCTAssertEqual(Int(((karamazov.fractionComplete ?? -1) * 100).rounded()), 39)

        let expanse = try XCTUnwrap(snapshot.pausedRows.first)
        XCTAssertEqual(expanse.detail, "Series · S1 E3")
        XCTAssertNil(expanse.fractionComplete)
    }

    func testFractionIsNilWhenLengthIsMissingOrTheUnitsDoNotMatch() {
        let zero = row(
            type: .book,
            title: "Zero",
            length: ItemLength(value: 0, unit: .pages),
            progress: .page(10)
        )
        XCTAssertEqual(zero.progressText, "Page 10")
        XCTAssertNil(zero.fractionComplete)

        let mismatch = row(
            type: .book,
            title: "Mismatch",
            length: ItemLength(value: 10, unit: .episodes),
            progress: .page(10)
        )
        XCTAssertNil(mismatch.fractionComplete)

        let pastTheEnd = row(
            type: .course,
            title: "Past the end",
            length: ItemLength(value: 8, unit: .lessons),
            progress: .lessons(20)
        )
        XCTAssertEqual(pastTheEnd.fractionComplete, 1)
        XCTAssertEqual(pastTheEnd.detail, "Course · 20 lessons")
    }

    private func row(type: ItemType, title: String, length: ItemLength, progress: AttemptProgress) -> NowListRow {
        let item = Item(
            type: type,
            title: title,
            length: length,
            added: added,
            attempts: [Attempt(start: .day(added), progress: progress)]
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dummy.md")
        return NowListRow(stored: StoredItem(document: ItemDocument(item: item, body: ""), url: url, relativePath: "x.md"))
    }
}
