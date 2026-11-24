import XCTest
@testable import CairnImport
import CairnModel
import CairnMetadata

final class ReviewListStoreTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-review-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testSaveAndLoadRoundTripPreservesRowsCandidatesAndRawFields() throws {
        let root = try makeTempDir()
        let store = ReviewListStore(libraryRoot: root)
        let date = CalendarDate(year: 2026, month: 11, day: 24)

        let candidate = LookupCandidate(
            type: .book,
            title: "Dune",
            creator: "Frank Herbert",
            year: 1965,
            length: ItemLength(value: 412, unit: .pages),
            ids: ["open_library": "OL893415W", "isbn13": "9780441013593"],
            link: URL(string: "https://openlibrary.org/works/OL893415W"),
            coverURL: URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg"),
            matchSource: "open_library",
            needsLookup: false
        )

        let list = ReviewList(
            service: "goodreads",
            date: date,
            rows: [
                ReviewRow(
                    rowKey: "234225",
                    title: "Dune",
                    creator: "Frank Herbert",
                    year: 1965,
                    rawFields: [
                        "Book Id": "234225",
                        "Title": "Dune",
                        "Author": "Frank Herbert",
                        "ISBN13": "=\"9780441013593\"",
                        "My Review": "Great book,\n\"classic\" sci-fi #1",
                        "Private Notes": "",
                    ],
                    candidates: [candidate],
                    status: .pending
                ),
                ReviewRow(
                    rowKey: "999",
                    title: "Obscure Pamphlet",
                    creator: nil,
                    year: nil,
                    rawFields: ["Book Id": "999", "Title": "Obscure Pamphlet"],
                    candidates: [],
                    status: .skipped
                ),
            ]
        )

        let url = store.fileURL(service: "goodreads", date: date)
        XCTAssertEqual(url.lastPathComponent, "goodreads-2026-11-24.yaml")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Imports")

        try store.save(list, to: url)
        let loaded = try store.load(at: url)
        XCTAssertEqual(loaded, list)
    }

    func testSkippedRowKeysAggregatesAcrossAllFilesForService() throws {
        let root = try makeTempDir()
        let store = ReviewListStore(libraryRoot: root)

        let list1 = ReviewList(
            service: "goodreads",
            date: CalendarDate(year: 2026, month: 11, day: 20),
            rows: [
                ReviewRow(rowKey: "101", title: "Book A", rawFields: [:], candidates: [], status: .skipped),
                ReviewRow(rowKey: "102", title: "Book B", rawFields: [:], candidates: [], status: .pending),
            ]
        )
        let list2 = ReviewList(
            service: "goodreads",
            date: CalendarDate(year: 2026, month: 11, day: 24),
            rows: [
                ReviewRow(rowKey: "201", title: "Book C", rawFields: [:], candidates: [], status: .skipped),
                ReviewRow(rowKey: "202", title: "Book D", rawFields: [:], candidates: [], status: .resolved),
            ]
        )
        let otherService = ReviewList(
            service: "imdb",
            date: CalendarDate(year: 2026, month: 11, day: 24),
            rows: [
                ReviewRow(rowKey: "tt999", title: "Film X", rawFields: [:], candidates: [], status: .skipped),
            ]
        )

        try store.save(list1, to: store.fileURL(service: "goodreads", date: list1.date))
        try store.save(list2, to: store.fileURL(service: "goodreads", date: list2.date))
        try store.save(otherService, to: store.fileURL(service: "imdb", date: otherService.date))

        let skipped = try store.skippedRowKeys(service: "goodreads")
        XCTAssertEqual(skipped, Set(["101", "201"]))
    }

    func testMergeAndSavePreservesSkippedAndResolvedRowsAndUpdateRowStatusTransitions() throws {
        let root = try makeTempDir()
        let store = ReviewListStore(libraryRoot: root)
        let date = CalendarDate(year: 2026, month: 11, day: 24)

        let emptyResult = try store.mergeAndSave(service: "goodreads", date: date, newPendingRows: [])
        XCTAssertNil(emptyResult)

        let rowA = ReviewRow(rowKey: "A", title: "Alpha", rawFields: ["Title": "Alpha"], candidates: [], status: .pending)
        let rowB = ReviewRow(rowKey: "B", title: "Beta", rawFields: ["Title": "Beta"], candidates: [], status: .pending)
        let url = try XCTUnwrap(try store.mergeAndSave(service: "goodreads", date: date, newPendingRows: [rowA, rowB]))

        _ = try store.updateRowStatus(rowKey: "A", status: .skipped, in: url)

        // Same-day re-import merges pending row C and keeps A as skipped
        let rowC = ReviewRow(rowKey: "C", title: "Gamma", rawFields: ["Title": "Gamma"], candidates: [], status: .pending)
        _ = try store.mergeAndSave(service: "goodreads", date: date, newPendingRows: [rowB, rowC])

        let loaded = try store.load(at: url)
        XCTAssertEqual(loaded.rows.first(where: { $0.rowKey == "A" })?.status, .skipped)
        XCTAssertEqual(loaded.rows.first(where: { $0.rowKey == "B" })?.status, .pending)
        XCTAssertEqual(loaded.rows.first(where: { $0.rowKey == "C" })?.status, .pending)

        _ = try store.updateRowStatus(rowKey: "B", status: .resolved, in: url)
        _ = try store.updateRowStatus(rowKey: "C", status: .skipped, in: url)
        XCTAssertTrue(try store.loadPendingLists(service: "goodreads").isEmpty)
    }
}
