import XCTest
@testable import CairnPieces
import CairnModel
import CairnLibrary

final class ClippingsReaderTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClippingsReaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rawRoot, withIntermediateDirectories: true)
        if let real = realpath(rawRoot.path, nil) {
            tempRoot = URL(fileURLWithPath: String(cString: real), isDirectory: true)
            free(real)
        } else {
            tempRoot = rawRoot
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testParsesFrontmatterFieldsAndClassifiesSites() throws {
        let articleURL = tempRoot.appendingPathComponent("Carbon Tax.md")
        try """
        ---
        title: "The case for a carbon border tax: part 1"
        source: https://www.economist.com/finance/2026/11/20/carbon-tax
        created: 2026-11-20
        description: |
          Long summary that should be ignored
        tags:
          - economics
          - climate
        ---
        # Body heading
        Some article body text...
        """.write(to: articleURL, atomically: true, encoding: .utf8)

        let videoURL = tempRoot.appendingPathComponent("LLM Scratch.md")
        try """
        ---
        title: Building an LLM from scratch
        source: https://youtu.be/kCc8FmEb1nY
        created: 2026-11-21T18:42:10Z
        ---
        Body
        """.write(to: videoURL, atomically: true, encoding: .utf8)

        let episodeSubdir = tempRoot.appendingPathComponent("Podcasts", isDirectory: true)
        try FileManager.default.createDirectory(at: episodeSubdir, withIntermediateDirectories: true)
        let episodeURL = episodeSubdir.appendingPathComponent("Planet Money.md")
        try "---\r\ntitle: Planet Money Tariff Episode\r\nsource: https://www.npr.org/2026/11/22/pm\r\ncreated: 2026-11-22T09:10:00+01:00\r\n---\r\nTranscript\r\n"
            .write(to: episodeURL, atomically: true, encoding: .utf8)

        let pieces = try ClippingsReader.readAll(in: tempRoot, siteLists: .default)
        XCTAssertEqual(pieces.count, 3)

        let byTitle = Dictionary(uniqueKeysWithValues: pieces.map { ($0.title, $0) })

        let article = try XCTUnwrap(byTitle["The case for a carbon border tax: part 1"])
        XCTAssertEqual(article.kind, .article)
        XCTAssertEqual(article.site, "economist.com")
        XCTAssertEqual(article.sourceURL?.absoluteString, "https://www.economist.com/finance/2026/11/20/carbon-tax")
        XCTAssertEqual(article.finishedAt, CalendarDate(year: 2026, month: 11, day: 20))
        XCTAssertEqual(article.origin, .clippings(articleURL))

        let video = try XCTUnwrap(byTitle["Building an LLM from scratch"])
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.site, "youtu.be")
        XCTAssertEqual(video.finishedAt, CalendarDate(year: 2026, month: 11, day: 21))

        let episode = try XCTUnwrap(byTitle["Planet Money Tariff Episode"])
        XCTAssertEqual(episode.kind, .episode)
        XCTAssertEqual(episode.site, "npr.org")
        XCTAssertEqual(episode.finishedAt, CalendarDate(year: 2026, month: 11, day: 22))
    }

    func testFallbacksForMissingTitleBlankSourceAndUndatedNotes() throws {
        let undatedURL = tempRoot.appendingPathComponent("Undated Note Name.md")
        try """
        ---
        source: ""
        created:
        ---
        Note body without a title or date.
        """.write(to: undatedURL, atomically: true, encoding: .utf8)

        let noFrontmatterURL = tempRoot.appendingPathComponent("Plain Markdown Note.md")
        try "# Just a heading\nNo YAML frontmatter here.\n"
            .write(to: noFrontmatterURL, atomically: true, encoding: .utf8)

        // Ignored files: non-.md and hidden directory
        try "not markdown".write(to: tempRoot.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let hiddenDir = tempRoot.appendingPathComponent(".obsidian", isDirectory: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try "---\ntitle: Hidden\n---\n".write(to: hiddenDir.appendingPathComponent("config.md"), atomically: true, encoding: .utf8)

        let pieces = try ClippingsReader.readAll(in: tempRoot, siteLists: .default)
        XCTAssertEqual(pieces.count, 2)

        let byTitle = Dictionary(uniqueKeysWithValues: pieces.map { ($0.title, $0) })

        let undated = try XCTUnwrap(byTitle["Undated Note Name"])
        XCTAssertNil(undated.sourceURL)
        XCTAssertEqual(undated.site, "(no link)")
        XCTAssertEqual(undated.kind, .article)
        XCTAssertNil(undated.finishedAt)

        let plain = try XCTUnwrap(byTitle["Plain Markdown Note"])
        XCTAssertNil(plain.sourceURL)
        XCTAssertEqual(plain.site, "(no link)")
        XCTAssertEqual(plain.kind, .article)
        XCTAssertNil(plain.finishedAt)
    }

    func testReaderNeverModifiesFilesOrDirectory() throws {
        let noteURL = tempRoot.appendingPathComponent("Immutable.md")
        let originalContent = "---\ntitle: Immutable\nsource: https://example.com\ncreated: 2026-11-24\n---\nBody\n"
        try originalContent.write(to: noteURL, atomically: true, encoding: .utf8)

        let pastDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: pastDate], ofItemAtPath: noteURL.path)

        let beforeFiles = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        _ = try ClippingsReader.readAll(in: tempRoot, siteLists: .default)
        let afterFiles = try FileManager.default.contentsOfDirectory(atPath: tempRoot.path)
        let afterContent = try String(contentsOf: noteURL, encoding: .utf8)
        let attrs = try FileManager.default.attributesOfItem(atPath: noteURL.path)

        XCTAssertEqual(beforeFiles, afterFiles)
        XCTAssertEqual(afterContent, originalContent)
        XCTAssertEqual(attrs[.modificationDate] as? Date, pastDate)
    }

    func testFastHeaderOnlyScanReads4500LargeNotesWellUnderOneSecond() throws {
        let count = 4_500
        let largeBody = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. ", count: 250) // ~14 KB per note

        for i in 0..<count {
            let fileURL = tempRoot.appendingPathComponent("note-\(i).md")
            let content = """
            ---
            title: Note \(i)
            source: https://economist.com/article/\(i)
            created: 2026-11-\(String(format: "%02d", (i % 24) + 1))
            ---
            \(largeBody)
            """
            try content.write(to: fileURL, atomically: false, encoding: .utf8)
        }

        let start = CFAbsoluteTimeGetCurrent()
        let pieces = try ClippingsReader.readAll(in: tempRoot, siteLists: .default)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // CI's simulator is slower than a Mac and has taken 1.05 s.
        #if targetEnvironment(simulator)
        let limit = 3.0
        #else
        let limit = 1.0
        #endif
        XCTAssertEqual(pieces.count, count)
        XCTAssertLessThan(elapsed, limit, "Expected 4,500 large notes to scan header-only in <\(limit)s, took \(elapsed)s")
    }

    func testFolderWatcherFiresWhenNoteAddedOrEdited() throws {
        let expectation = expectation(description: "Watcher detects new note")
        expectation.assertForOverFulfill = false

        let watcher = DebouncedFolderWatcher(url: tempRoot, latency: 0.1) {
            expectation.fulfill()
        }
        defer { watcher.stop() }

        let newNote = tempRoot.appendingPathComponent("Fresh Clipping.md")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
            try? "---\ntitle: Fresh Clipping\nsource: https://example.com/fresh\ncreated: 2026-11-24\n---\nHello\n"
                .write(to: newNote, atomically: true, encoding: .utf8)
        }

        wait(for: [expectation], timeout: 3.0)
    }
}
