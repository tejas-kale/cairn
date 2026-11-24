import XCTest
@testable import CairnMetadata

final class ShareInboxTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CairnShareInboxTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testEnqueueAndDrainRoundTripCleansUpJSONFiles() throws {
        let inbox = ShareInbox(directory: tempDir)
        let url = URL(string: "https://openlibrary.org/works/OL893415W")!

        let writtenFile = try inbox.enqueue(url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: writtenFile.path))
        XCTAssertEqual(writtenFile.pathExtension, "json")

        let drained = inbox.drain()
        XCTAssertEqual(drained.count, 1)
        XCTAssertEqual(drained[0].url, url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: writtenFile.path))

        XCTAssertEqual(inbox.drain(), [])
    }

    func testDrainOrdersOldestFirstBySharedAtAndToleratesDuplicateEnqueuesAndFiles() throws {
        let inbox = ShareInbox(directory: tempDir)
        let firstURL = URL(string: "https://www.imdb.com/title/tt1375666/")!
        let secondURL = URL(string: "https://www.goodreads.com/book/show/234225")!
        let thirdURL = URL(string: "https://letterboxd.com/film/dune-2021/")!

        let t1 = Date(timeIntervalSince1970: 1_700_000_000.001)
        let t2 = Date(timeIntervalSince1970: 1_700_000_000.002)
        let t3 = Date(timeIntervalSince1970: 1_700_000_010.000)
        let t4 = Date(timeIntervalSince1970: 1_700_000_020.000)

        // Enqueue out of chronological order
        let f3 = try inbox.enqueue(thirdURL, sharedAt: t3)
        let f1 = try inbox.enqueue(firstURL, sharedAt: t1)
        let f2 = try inbox.enqueue(secondURL, sharedAt: t2)
        let dupEnqueue = try inbox.enqueue(firstURL, sharedAt: t4)

        // Also place a duplicate copy of f1's JSON under a different filename (same payload id)
        let copiedFile = tempDir.appendingPathComponent("zzz-duplicate-copy.json")
        try FileManager.default.copyItem(at: f1, to: copiedFile)

        let drained = inbox.drain()
        XCTAssertEqual(drained.map(\.url), [firstURL, secondURL, thirdURL, firstURL])

        for file in [f1, f2, f3, dupEnqueue, copiedFile] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testDrainMissingDirectoryAndCorruptJSONAndPreservesNonJSONFiles() throws {
        let inbox = ShareInbox(directory: tempDir)
        XCTAssertEqual(inbox.drain(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.path))

        let validURL = URL(string: "https://books.apple.com/us/book/dune/id597940003")!
        let validFile = try inbox.enqueue(validURL)

        let corruptFile = tempDir.appendingPathComponent("000-corrupt.json")
        try Data("{not valid json".utf8).write(to: corruptFile)

        let invalidSchemeJSON = tempDir.appendingPathComponent("001-ftp.json")
        let invalidPayload = SharedLinkPayload(url: URL(string: "ftp://example.com/file")!, sharedAt: Date())
        try JSONEncoder().encode(invalidPayload).write(to: invalidSchemeJSON)

        let inFlightTemp = tempDir.appendingPathComponent("999-inflight.tmp")
        try Data("partial".utf8).write(to: inFlightTemp)

        let drained = inbox.drain()
        XCTAssertEqual(drained.map(\.url), [validURL])
        XCTAssertFalse(FileManager.default.fileExists(atPath: validFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: corruptFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: invalidSchemeJSON.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inFlightTemp.path))
    }

    func testFirstHTTPURLInTextExtractsHTTPOrHTTPSOnly() {
        XCTAssertEqual(
            ShareInbox.firstHTTPURL(in: "Check out this book\nhttps://www.goodreads.com/book/show/234225\nthanks!")?.absoluteString,
            "https://www.goodreads.com/book/show/234225"
        )
        XCTAssertEqual(
            ShareInbox.firstHTTPURL(in: "ftp://ignored.example.com and http://example.com/course")?.absoluteString,
            "http://example.com/course"
        )
        XCTAssertNil(ShareInbox.firstHTTPURL(in: "Just plain text without any link"))
        XCTAssertNil(ShareInbox.firstHTTPURL(in: "file:///Users/test/book.pdf"))
    }
}
