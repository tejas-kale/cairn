import XCTest
@testable import CairnImport
import CairnModel
import CairnLibrary
import CairnMetadata
import CairnQueue

final class GoodreadsImporterTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-goodreads-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeImporter(
        root: URL,
        today: CalendarDate = CalendarDate(year: 2026, month: 11, day: 24),
        handler: @escaping MockHTTPFetcher.Handler
    ) -> GoodreadsImporter {
        let fetcher = MockHTTPFetcher(handler: handler)
        let client = OpenLibraryClient(
            fetcher: fetcher,
            rateLimiter: RateLimiter(minimumIntervalsByHost: [:])
        )
        return GoodreadsImporter(
            libraryStore: LibraryStore(root: root),
            bookLookup: client,
            today: { today }
        )
    }

    private let goodreadsHeader = "Book Id,Title,Author,Author l-f,Additional Authors,ISBN,ISBN13,My Rating,Average Rating,Publisher,Binding,Number of Pages,Year Published,Original Publication Year,Date Read,Date Added,Bookshelves,Bookshelves with positions,Exclusive Shelf,My Review,Spoiler,Private Notes,Read Count,Owned Copies"

    func testImportsReadBookWithISBNFormulaStrippingDateReadReadCountRatingBindingAndNotes() async throws {
        let root = try makeTempDir()
        let importer = makeImporter(root: root) { request in
            let url = request.url!
            if url.path == "/search.json",
               let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               comps.queryItems?.contains(where: { $0.name == "isbn" && $0.value == "9780441013593" }) == true {
                let json = """
                {
                  "numFound": 1,
                  "docs": [
                    {
                      "key": "/works/OL893415W",
                      "title": "Dune",
                      "author_name": ["Frank Herbert"],
                      "first_publish_year": 1965,
                      "number_of_pages_median": 412,
                      "isbn": ["9780441013593"],
                      "cover_i": 8231856
                    }
                  ]
                }
                """
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(#"{"numFound":0,"docs":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        234225,"Dune (Dune, #1)",Frank Herbert,"Herbert, Frank",,="0441172717",="9780441013593",5,4.27,Ace,Paperback,412,1990,1965,2024/05/12,2020/01/03,"sci-fi, favorites","sci-fi (#1)",read,"A towering achievement.",,"Check appendix",3,1
        """

        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.addedCount, 1)
        XCTAssertEqual(report.updatedCount, 0)
        XCTAssertEqual(report.reviewCount, 0)
        XCTAssertNil(report.reviewListURL)

        let snapshot = try LibraryStore(root: root).loadAll()
        XCTAssertEqual(snapshot.items.count, 1)
        let stored = try XCTUnwrap(snapshot.items.first)
        let item = stored.item

        XCTAssertEqual(item.type, .book)
        XCTAssertEqual(item.title, "Dune")
        XCTAssertEqual(item.creator, "Frank Herbert")
        XCTAssertEqual(item.year, 1965)
        XCTAssertEqual(item.length, ItemLength(value: 412, unit: .pages))
        XCTAssertEqual(item.ids["goodreads"], "234225")
        XCTAssertEqual(item.ids["isbn13"], "9780441013593")
        XCTAssertEqual(item.ids["open_library"], "OL893415W")
        XCTAssertEqual(item.added, CalendarDate(year: 2020, month: 1, day: 3))
        XCTAssertEqual(item.rating, Rating(value: 5, scale: 5, origin: .goodreads))
        XCTAssertEqual(item.status, .done)
        XCTAssertFalse(item.queued)
        XCTAssertTrue(item.tags.isEmpty) // Custom bookshelves ignored

        // Read Count = 3 -> 2 unknown-date finished attempts + 1 finished attempt on 2024-05-12
        XCTAssertEqual(item.attempts.count, 3)
        XCTAssertEqual(item.attempts[0], Attempt(start: .unknown, end: .unknown, outcome: .finished, format: .paper, origin: .goodreads))
        XCTAssertEqual(item.attempts[1], Attempt(start: .unknown, end: .unknown, outcome: .finished, format: .paper, origin: .goodreads))
        XCTAssertEqual(item.attempts[2], Attempt(
            start: .unknown,
            end: .day(CalendarDate(year: 2024, month: 5, day: 12)),
            outcome: .finished,
            format: .paper,
            origin: .goodreads
        ))

        XCTAssertTrue(stored.document.body.contains("A towering achievement."))
        XCTAssertTrue(stored.document.body.contains("Check appendix"))
    }

    func testImportsReadBookWithBlankDateReadAsUnknownPrecision() async throws {
        let root = try makeTempDir()
        let importer = makeImporter(root: root) { request in
            let url = request.url!
            let json = """
            {
              "numFound": 1,
              "docs": [
                {
                  "key": "/works/OL1W",
                  "title": "Foundation",
                  "author_name": ["Isaac Asimov"],
                  "first_publish_year": 1951
                }
              ]
            }
            """
            return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        111,Foundation,Isaac Asimov,"Asimov, Isaac",,="",="",0,4.17,Bantam,Kindle Edition,255,2004,1951,,2019/08/10,,,read,,, ,1,0
        """

        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.addedCount, 1)

        let snapshot = try LibraryStore(root: root).loadAll()
        let item = try XCTUnwrap(snapshot.items.first?.item)
        XCTAssertNil(item.rating) // 0 means unrated
        XCTAssertEqual(item.status, .done)
        XCTAssertEqual(item.attempts.count, 1)
        XCTAssertEqual(item.attempts[0].end, .unknown)
        XCTAssertEqual(item.attempts[0].format, .ebook)
        XCTAssertEqual(item.attempts[0].origin, .goodreads)
        XCTAssertEqual(item.length, ItemLength(value: 255, unit: .pages))
    }

    func testCurrentlyReadingAndToReadLandAtTheBottomOldestFirst() async throws {
        let root = try makeTempDir()
        let library = LibraryStore(root: root)
        try library.initializeIfNeeded()

        // Pre-existing queued item that must remain above newly imported to-read items
        let existingQueued = Item(
            id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!,
            type: .book,
            title: "Existing Top Book",
            added: CalendarDate(year: 2026, month: 1, day: 1),
            queued: true
        )
        try library.addItem(ItemDocument(item: existingQueued))

        let importer = makeImporter(root: root, today: CalendarDate(year: 2026, month: 11, day: 24)) { request in
            let url = request.url!
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let q = comps?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            let isbn = comps?.queryItems?.first(where: { $0.name == "isbn" })?.value ?? ""

            let json: String
            if isbn == "9780143127741" {
                json = #"{"numFound":1,"docs":[{"key":"/works/OL10W","title":"Reading Now","author_name":["Author One"]}]}"#
            } else if q.contains("Newer Queued") {
                json = #"{"numFound":1,"docs":[{"key":"/works/OL20W","title":"Newer Queued","author_name":["Author Two"]}]}"#
            } else if q.contains("Oldest Queued") {
                json = #"{"numFound":1,"docs":[{"key":"/works/OL30W","title":"Oldest Queued","author_name":["Author Three"]}]}"#
            } else {
                json = #"{"numFound":0,"docs":[]}"#
            }
            return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        10,Reading Now,Author One,,,="",="9780143127741",0,,,Audible Audio,300,2020,2020,,2026/05/01,"audio","audio (#1)",currently-reading,,, ,0,0
        20,Newer Queued,Author Two,,,="",="",0,,,Paperback,200,2021,2021,,2025/10/15,"want","want (#1)",to-read,,,,0,0
        30,Oldest Queued,Author Three,,,="",="",0,,,Paperback,220,2019,2019,,2023/02/01,,,to-read,,,,0,0
        """

        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.addedCount, 3)
        XCTAssertEqual(report.skippedCount, 0)

        let snapshot = try library.loadAll()
        XCTAssertEqual(snapshot.items.count, 4)

        let readingNow = try XCTUnwrap(snapshot.items.first { $0.item.ids["goodreads"] == "10" }?.item)
        XCTAssertEqual(readingNow.status, .inProgress)
        XCTAssertFalse(readingNow.queued)
        XCTAssertEqual(readingNow.attempts.count, 1)
        XCTAssertEqual(readingNow.attempts[0].start, .unknown)
        XCTAssertNil(readingNow.attempts[0].end)
        XCTAssertNil(readingNow.attempts[0].outcome)
        XCTAssertEqual(readingNow.attempts[0].format, .audiobook)
        XCTAssertEqual(readingNow.attempts[0].origin, .goodreads)

        let oldest = try XCTUnwrap(snapshot.items.first { $0.item.ids["goodreads"] == "30" }?.item)
        let newer = try XCTUnwrap(snapshot.items.first { $0.item.ids["goodreads"] == "20" }?.item)
        XCTAssertEqual(oldest.added, CalendarDate(year: 2023, month: 2, day: 1))
        XCTAssertEqual(newer.added, CalendarDate(year: 2025, month: 10, day: 15))

        // Queue order: existing item first, then newly queued at bottom sorted oldest Date Added first
        XCTAssertEqual(snapshot.queuedItems.map(\.id), [existingQueued.id, oldest.id, newer.id])
    }

    func testCustomExclusiveShelvesAreIgnoredButTheBookIsImportedFromItsReadDatesCountAndRating() async throws {
        let root = try makeTempDir()
        let library = LibraryStore(root: root)
        let importer = makeImporter(root: root) { request in
            let url = request.url!
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            let json: String
            if q.contains("Finished Elsewhere") {
                json = #"{"numFound":1,"docs":[{"key":"/works/OL40W","title":"Finished Elsewhere","author_name":["Author Four"]}]}"#
            } else if q.contains("Someday Maybe") {
                json = #"{"numFound":1,"docs":[{"key":"/works/OL41W","title":"Someday Maybe","author_name":["Author Five"]}]}"#
            } else {
                json = #"{"numFound":0,"docs":[]}"#
            }
            return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        40,Finished Elsewhere,Author Four,,,="",="",4,,,Paperback,150,2018,2018,2024/03/02,2022/01/01,"favourites","favourites (#1)",favourites,,,,2,0
        41,Someday Maybe,Author Five,,,="",="",0,,,Paperback,180,2019,2019,,2023/05/06,"maybe","maybe (#1)",maybe,,,,0,0
        """
        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.addedCount, 2)
        XCTAssertEqual(report.skippedCount, 0)

        let snapshot = try library.loadAll()
        let finished = try XCTUnwrap(snapshot.items.first { $0.item.ids["goodreads"] == "40" }?.item)
        XCTAssertEqual(finished.status, .done)
        XCTAssertEqual(finished.attempts.map(\.end), [.unknown, .day(CalendarDate(year: 2024, month: 3, day: 2))])
        XCTAssertEqual(finished.rating, Rating(value: 4, scale: 5, origin: .goodreads))
        XCTAssertTrue(finished.tags.isEmpty)

        let unread = try XCTUnwrap(snapshot.items.first { $0.item.ids["goodreads"] == "41" }?.item)
        XCTAssertEqual(unread.status, .queued)
        XCTAssertTrue(unread.attempts.isEmpty)
        XCTAssertEqual(unread.added, CalendarDate(year: 2023, month: 5, day: 6))
    }

    func testISBNLookupFirstThenTitleAuthorAndAmbiguousOrUnmatchedGoToReviewList() async throws {
        let root = try makeTempDir()
        var queriedPaths: [String] = []
        let importer = makeImporter(root: root, today: CalendarDate(year: 2026, month: 11, day: 24)) { request in
            let url = request.url!
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            queriedPaths.append(url.query ?? "")
            let isbn = comps?.queryItems?.first(where: { $0.name == "isbn" })?.value ?? ""
            let q = comps?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""

            if isbn == "9780000000002" {
                // ISBN miss -> should fall back to Title + Author search
                return (Data(#"{"numFound":0,"docs":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if url.path == "/isbn/9780000000002.json" {
                return (Data(), MockHTTPFetcher.okResponse(url: url, statusCode: 404))
            }
            if q.contains("Fallback Match") {
                let json = #"{"numFound":1,"docs":[{"key":"/works/OL55W","title":"Fallback Match","author_name":["Jane Doe"],"first_publish_year":2012}]}"#
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if q.contains("Ambiguous Book") {
                let json = """
                {
                  "numFound": 2,
                  "docs": [
                    {"key":"/works/OL101W","title":"Ambiguous Book","author_name":["Sam Smith"],"first_publish_year":2001},
                    {"key":"/works/OL102W","title":"Ambiguous Book","author_name":["Sam Smith"],"first_publish_year":2015}
                  ]
                }
                """
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(#"{"numFound":0,"docs":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        501,Fallback Match,Jane Doe,,,="",="9780000000002",4,,,Paperback,180,2012,2012,2024/01/15,2024/01/01,,,read,,,,1,0
        502,Ambiguous Book,Sam Smith,,,="",="",0,,,Paperback,250,2015,2015,,2024/02/01,,,to-read,,,,0,0
        503,Completely Unknown Zine,No One,,,="",="",0,,,Paperback,40,2020,2020,,2024/03/01,,,to-read,,,,0,0
        """

        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.addedCount, 1)
        XCTAssertEqual(report.reviewCount, 2)
        let reviewURL = try XCTUnwrap(report.reviewListURL)
        XCTAssertEqual(reviewURL.lastPathComponent, "goodreads-2026-11-24.yaml")

        // Verify ISBN13 was queried before Title+Author for row 501
        let isbnQueryIndex = try XCTUnwrap(queriedPaths.firstIndex(where: { $0.contains("isbn=9780000000002") }))
        let titleQueryIndex = try XCTUnwrap(queriedPaths.firstIndex(where: { $0.contains("Fallback") }))
        XCTAssertLessThan(isbnQueryIndex, titleQueryIndex)

        let reviewList = try ReviewListStore(libraryRoot: root).load(at: reviewURL)
        XCTAssertEqual(reviewList.rows.count, 2)
        XCTAssertEqual(reviewList.rows[0].rowKey, "502")
        XCTAssertEqual(reviewList.rows[0].status, .pending)
        XCTAssertEqual(reviewList.rows[0].candidates.count, 2)
        XCTAssertEqual(reviewList.rows[1].rowKey, "503")
        XCTAssertEqual(reviewList.rows[1].status, .pending)
        XCTAssertTrue(reviewList.rows[1].candidates.isEmpty)
    }

    func testSkipsIgnoredIDsAndSkippedReviewRowsAcrossReimports() async throws {
        let root = try makeTempDir()
        let library = LibraryStore(root: root)
        try library.initializeIfNeeded()

        var config = CairnConfig.default
        config.addIgnoredIDs(["goodreads": "601", "open_library": "OL999W"])
        try library.configStore.save(config)

        let reviewStore = ReviewListStore(libraryRoot: root)
        let priorList = ReviewList(
            service: "goodreads",
            date: CalendarDate(year: 2026, month: 11, day: 10),
            rows: [
                ReviewRow(rowKey: "602", title: "Previously Skipped", rawFields: [:], candidates: [], status: .skipped),
            ]
        )
        try reviewStore.save(priorList, to: reviewStore.fileURL(service: "goodreads", date: priorList.date))

        var requestedTitles: [String] = []
        let importer = makeImporter(root: root) { request in
            let url = request.url!
            requestedTitles.append(url.absoluteString)
            if url.absoluteString.contains("Ignored%20By%20OL") {
                let json = #"{"numFound":1,"docs":[{"key":"/works/OL999W","title":"Ignored By OL","author_name":["Author"]}]}"#
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            let json = #"{"numFound":1,"docs":[{"key":"/works/OL777W","title":"Allowed Book","author_name":["Author"]}]}"#
            return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        601,Ignored By Goodreads ID,Author,,,="",="",0,,,Paperback,100,2020,2020,,2024/01/01,,,to-read,,,,0,0
        602,Previously Skipped,Author,,,="",="",0,,,Paperback,100,2020,2020,,2024/01/01,,,to-read,,,,0,0
        603,Ignored By OL,Author,,,="",="",0,,,Paperback,100,2020,2020,,2024/01/01,,,to-read,,,,0,0
        604,Allowed Book,Author,,,="",="",0,,,Paperback,100,2020,2020,,2024/01/01,,,to-read,,,,0,0
        """

        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.addedCount, 1)
        XCTAssertEqual(report.skippedCount, 3)

        // 601 and 602 must not even trigger Open Library requests
        XCTAssertFalse(requestedTitles.contains { $0.contains("Ignored%20By%20Goodreads") })
        XCTAssertFalse(requestedTitles.contains { $0.contains("Previously%20Skipped") })

        let snapshot = try library.loadAll()
        XCTAssertEqual(snapshot.items.map(\.item.title), ["Allowed Book"])
    }

    func testReimportIsIdempotentPreservesOwnerEditsAndAddsOnlyNewProgress() async throws {
        let root = try makeTempDir()
        let library = LibraryStore(root: root)
        let importer = makeImporter(root: root, today: CalendarDate(year: 2026, month: 11, day: 24)) { request in
            let url = request.url!
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let isbn = comps?.queryItems?.first(where: { $0.name == "isbn" })?.value ?? ""
            let q = comps?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""

            if isbn == "9780441013593" {
                let json = #"{"numFound":1,"docs":[{"key":"/works/OL893415W","title":"Dune","author_name":["Frank Herbert"],"first_publish_year":1965,"number_of_pages_median":412,"isbn":["9780441013593"]}]}"#
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if q.contains("Piranesi") {
                let json = #"{"numFound":1,"docs":[{"key":"/works/OL21W","title":"Piranesi","author_name":["Susanna Clarke"],"first_publish_year":2020}]}"#
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            if q.contains("Solaris") {
                let json = #"{"numFound":1,"docs":[{"key":"/works/OL22W","title":"Solaris","author_name":["Stanislaw Lem"],"first_publish_year":1961}]}"#
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(#"{"numFound":0,"docs":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csvV1 = """
        \(goodreadsHeader)
        234225,Dune,Frank Herbert,,,="",="9780441013593",4,,,Paperback,412,1990,1965,2023/04/10,2023/01/01,,,read,"Original review",, ,1,0
        700,Piranesi,Susanna Clarke,,,="",="",0,,,Hardcover,245,2020,2020,,2024/05/01,,,to-read,,,,0,0
        701,Solaris,Stanislaw Lem,,,="",="",0,,,Paperback,204,1970,1961,,2024/06/01,,,currently-reading,,,,0,0
        """

        let firstReport = try await importer.importCSV(csvV1)
        XCTAssertEqual(firstReport.addedCount, 3)

        // Owner edits Dune's title, rating, and Markdown body
        var snap1 = try library.loadAll()
        let duneStored = try XCTUnwrap(snap1.items.first { $0.item.ids["goodreads"] == "234225" })
        var editedDune = duneStored.document
        editedDune.item.title = "Dune (Annotated)"
        editedDune.item.rating = Rating(value: 3, scale: 5, origin: .cairn)
        editedDune.body = "Owner edited notes!\n"
        try library.updateItem(editedDune, at: duneStored.url)

        // Running the exact same CSV again must change nothing
        let repeatReport = try await importer.importCSV(csvV1)
        XCTAssertEqual(repeatReport.addedCount, 0)
        XCTAssertEqual(repeatReport.updatedCount, 0)

        let snap2 = try library.loadAll()
        let duneAfterRepeat = try XCTUnwrap(snap2.items.first { $0.id == duneStored.id })
        XCTAssertEqual(duneAfterRepeat.item.title, "Dune (Annotated)")
        XCTAssertEqual(duneAfterRepeat.item.rating, Rating(value: 3, scale: 5, origin: .cairn))
        XCTAssertEqual(duneAfterRepeat.document.body, "Owner edited notes!\n")
        XCTAssertEqual(duneAfterRepeat.item.attempts.count, 1)

        // Now re-import an updated Goodreads CSV:
        // - Dune Read Count increased 1 -> 2 with new Date Read, rating changed in CSV to 5 (must NOT overwrite owner's Cairn rating or body!)
        // - Piranesi moved to-read -> currently-reading (gains an open attempt but stays queued: the owner decides)
        // - Solaris moved currently-reading -> read with Date Read & rating 5 (the open attempt stays open)
        let csvV2 = """
        \(goodreadsHeader)
        234225,Dune,Frank Herbert,,,="",="9780441013593",5,,,Paperback,412,1990,1965,2026/10/01,2023/01/01,,,read,"New Goodreads review",, ,2,0
        700,Piranesi,Susanna Clarke,,,="",="",0,,,Hardcover,245,2020,2020,,2024/05/01,,,currently-reading,,,,0,0
        701,Solaris,Stanislaw Lem,,,="",="",5,,,Paperback,204,1970,1961,2026/11/01,2024/06/01,,,read,,,,1,0
        """

        let updateReport = try await importer.importCSV(csvV2)
        XCTAssertEqual(updateReport.addedCount, 0)
        XCTAssertEqual(updateReport.updatedCount, 3)

        let snap3 = try library.loadAll()
        let duneFinal = try XCTUnwrap(snap3.items.first { $0.id == duneStored.id })
        XCTAssertEqual(duneFinal.item.title, "Dune (Annotated)")
        XCTAssertEqual(duneFinal.item.rating, Rating(value: 3, scale: 5, origin: .cairn))
        XCTAssertEqual(duneFinal.document.body, "Owner edited notes!\n")
        XCTAssertEqual(duneFinal.item.attempts.count, 2)
        XCTAssertEqual(duneFinal.item.attempts[1].end, .day(CalendarDate(year: 2026, month: 10, day: 1)))

        let piranesiFinal = try XCTUnwrap(snap3.items.first { $0.item.ids["goodreads"] == "700" }?.item)
        XCTAssertTrue(piranesiFinal.queued)
        XCTAssertEqual(piranesiFinal.attempts.count, 1)
        XCTAssertNil(piranesiFinal.attempts[0].outcome)
        XCTAssertTrue(snap3.queueOrder.contains(piranesiFinal.id))

        let solarisFinal = try XCTUnwrap(snap3.items.first { $0.item.ids["goodreads"] == "701" }?.item)
        XCTAssertEqual(solarisFinal.attempts.count, 2)
        XCTAssertEqual(solarisFinal.attempts[0].outcome, .finished)
        XCTAssertEqual(solarisFinal.attempts[0].end, .day(CalendarDate(year: 2026, month: 11, day: 1)))
        XCTAssertNil(solarisFinal.attempts[1].outcome)
        XCTAssertEqual(solarisFinal.status, .inProgress)
        XCTAssertEqual(solarisFinal.rating, Rating(value: 5, scale: 5, origin: .goodreads))
    }

    func testReviewListResolutionByMatchByHandAndSkip() async throws {
        let root = try makeTempDir()
        let importer = makeImporter(root: root, today: CalendarDate(year: 2026, month: 11, day: 24)) { request in
            let url = request.url!
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let q = comps?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            if q.contains("Twins") {
                let json = """
                {
                  "numFound": 2,
                  "docs": [
                    {"key":"/works/OL1W","title":"Twins","author_name":["Author A"],"first_publish_year":2000},
                    {"key":"/works/OL2W","title":"Twins","author_name":["Author A"],"first_publish_year":2005}
                  ]
                }
                """
                return (Data(json.utf8), MockHTTPFetcher.okResponse(url: url))
            }
            return (Data(#"{"numFound":0,"docs":[]}"#.utf8), MockHTTPFetcher.okResponse(url: url))
        }

        let csv = """
        \(goodreadsHeader)
        801,Twins,Author A,,,="",="",4,,,Paperback,300,2000,2000,2024/01/05,2024/01/01,,,read,"Picked match",, ,1,0
        802,Private Zine,Me,,,="",="",0,,,Paperback,50,2022,2022,,2024/02/01,,,to-read,,,,0,0
        803,Skip Me,Someone,,,="",="",0,,,Paperback,120,2021,2021,,2024/03/01,,,to-read,,,,0,0
        """

        let report = try await importer.importCSV(csv)
        XCTAssertEqual(report.reviewCount, 3)
        let reviewURL = try XCTUnwrap(report.reviewListURL)

        let reviewStore = ReviewListStore(libraryRoot: root)
        let list = try reviewStore.load(at: reviewURL)

        // 1. Pick a match for row 801
        let row801 = try XCTUnwrap(list.rows.first { $0.rowKey == "801" })
        let matched = try await importer.resolveRowWithMatch(row801, candidate: row801.candidates[0], in: reviewURL)
        XCTAssertEqual(matched.item.ids["open_library"], "OL1W")
        XCTAssertEqual(matched.item.ids["goodreads"], "801")
        XCTAssertEqual(matched.item.rating, Rating(value: 4, scale: 5, origin: .goodreads))
        XCTAssertEqual(matched.item.status, .done)

        // 2. Enter by hand for row 802
        let row802 = try XCTUnwrap(list.rows.first { $0.rowKey == "802" })
        let handItem = try importer.resolveRowByHand(row802, title: "Private Zine Vol. 1", creator: "Me", year: 2022, pages: 50, in: reviewURL)
        XCTAssertEqual(handItem.item.title, "Private Zine Vol. 1")
        XCTAssertEqual(handItem.item.status, .queued)
        XCTAssertEqual(handItem.item.ids["goodreads"], "802")

        // 3. Skip row 803
        let row803 = try XCTUnwrap(list.rows.first { $0.rowKey == "803" })
        let afterSkip = try importer.skipRow(row803, in: reviewURL)
        XCTAssertTrue(afterSkip.pendingRows.isEmpty)

        // Re-importing the exact same CSV now skips 803, matches 801 & 802, and creates NO pending review items!
        let reimport = try await importer.importCSV(csv)
        XCTAssertEqual(reimport.addedCount, 0)
        XCTAssertEqual(reimport.updatedCount, 0)
        XCTAssertEqual(reimport.skippedCount, 1)
        XCTAssertEqual(reimport.reviewCount, 0)
    }
}

private final class MockHTTPFetcher: HTTPFetching, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var requests: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var recordedRequests: [URLRequest] {
        lock.withLock { requests }
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        return try await handler(request)
    }

    static func okResponse(url: URL, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil)!
    }
}
