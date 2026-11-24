import XCTest
@testable import CairnPieces
import CairnModel

final class DeepwellReaderTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        let rawRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeepwellReaderTests-\(UUID().uuidString)", isDirectory: true)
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

    func testReadsOnlyDoneItemsWithFinishedAtAndClassifiesBySite() throws {
        let articleURL = tempRoot.appendingPathComponent("2026-11-20-carbon-tax-11111111.md")
        try """
        ---
        id: "11111111-1111-1111-1111-111111111111"
        type: article
        title: "Carbon Tax Analysis"
        source_url: "https://www.economist.com/finance/carbon-tax"
        author: "Jane Doe"
        captured_at: 2026-11-15T08:00:00Z
        finished_at: 2026-11-20T19:45:12Z
        status: done
        progress: 1
        ---
        Article body
        """.write(to: articleURL, atomically: true, encoding: .utf8)

        let videoURL = tempRoot.appendingPathComponent("2026-11-21-llm-22222222.md")
        try """
        ---
        id: "22222222-2222-2222-2222-222222222222"
        type: youtube
        title: "LLM Lecture"
        source_url: "https://youtu.be/abc123"
        captured_at: 2026-11-10T10:00:00Z
        finished_at: 2026-11-21
        status: done
        ---
        """.write(to: videoURL, atomically: true, encoding: .utf8)

        let episodeURL = tempRoot.appendingPathComponent("2026-11-22-podcast-33333333.md")
        try """
        ---
        id: "33333333-3333-3333-3333-333333333333"
        type: podcast
        title: "Cautionary Tales"
        source_url: "https://www.pushkin.fm/podcasts/cautionary-tales/ep1"
        captured_at: 2026-11-01T12:00:00Z
        finished_at: 2026-11-22T09:10:00+01:00
        status: done
        ---
        """.write(to: episodeURL, atomically: true, encoding: .utf8)

        let unreadURL = tempRoot.appendingPathComponent("2026-11-23-unread-44444444.md")
        try """
        ---
        id: "44444444-4444-4444-4444-444444444444"
        type: article
        title: "Still Unread"
        source_url: "https://example.com/unread"
        captured_at: 2026-11-23T12:00:00Z
        status: unread
        ---
        """.write(to: unreadURL, atomically: true, encoding: .utf8)

        let readingURL = tempRoot.appendingPathComponent("2026-11-23-reading-55555555.md")
        try """
        ---
        id: "55555555-5555-5555-5555-555555555555"
        type: article
        title: "Currently Reading"
        source_url: "https://example.com/reading"
        captured_at: 2026-11-23T12:00:00Z
        status: reading
        progress: 0.4
        ---
        """.write(to: readingURL, atomically: true, encoding: .utf8)

        let pieces = try DeepwellReader.readAll(in: tempRoot, siteLists: .default)
        XCTAssertEqual(pieces.count, 3)

        let byTitle = Dictionary(uniqueKeysWithValues: pieces.map { ($0.title, $0) })

        let article = try XCTUnwrap(byTitle["Carbon Tax Analysis"])
        XCTAssertEqual(article.kind, .article)
        XCTAssertEqual(article.site, "economist.com")
        XCTAssertEqual(article.sourceURL?.absoluteString, "https://www.economist.com/finance/carbon-tax")
        XCTAssertEqual(article.finishedAt, CalendarDate(year: 2026, month: 11, day: 20))
        XCTAssertEqual(
            article.origin,
            .deepwell(itemID: "11111111-1111-1111-1111-111111111111", url: articleURL)
        )

        let video = try XCTUnwrap(byTitle["LLM Lecture"])
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.site, "youtu.be")
        XCTAssertEqual(video.finishedAt, CalendarDate(year: 2026, month: 11, day: 21))

        let episode = try XCTUnwrap(byTitle["Cautionary Tales"])
        XCTAssertEqual(episode.kind, .episode)
        XCTAssertEqual(episode.site, "pushkin.fm")
        XCTAssertEqual(episode.finishedAt, CalendarDate(year: 2026, month: 11, day: 22))
    }

    func testWithoutFinishedAtPieceIsUndatedAndNeverUsesCapturedAt() throws {
        let undatedURL = tempRoot.appendingPathComponent("2026-11-10-magazine-66666666.md")
        try """
        ---
        id: "66666666-6666-6666-6666-666666666666"
        type: magazine-article
        title: "Magazine Feature"
        captured_at: 2026-11-10T10:00:00Z
        status: done
        progress: 1
        ---
        """.write(to: undatedURL, atomically: true, encoding: .utf8)

        let nullFinishedURL = tempRoot.appendingPathComponent("2026-11-11-null-77777777.md")
        try """
        ---
        id: "77777777-7777-7777-7777-777777777777"
        type: youtube
        title: "Null Finished Video"
        source_url: ""
        captured_at: 2026-11-11T10:00:00Z
        finished_at: null
        status: done
        ---
        """.write(to: nullFinishedURL, atomically: true, encoding: .utf8)

        let pieces = try DeepwellReader.readAll(in: tempRoot, siteLists: .default)
        XCTAssertEqual(pieces.count, 2)

        let byTitle = Dictionary(uniqueKeysWithValues: pieces.map { ($0.title, $0) })

        let magazine = try XCTUnwrap(byTitle["Magazine Feature"])
        XCTAssertNil(magazine.finishedAt)
        XCTAssertNil(magazine.sourceURL)
        XCTAssertEqual(magazine.site, "(no link)")
        XCTAssertEqual(magazine.kind, .article)

        let nullFinished = try XCTUnwrap(byTitle["Null Finished Video"])
        XCTAssertNil(nullFinished.finishedAt)
        XCTAssertNil(nullFinished.sourceURL)
        XCTAssertEqual(nullFinished.kind, .article)
    }

    func testSkipsSpecialFoldersStubsDatalessAndConflictedFiles() throws {
        // Valid nested item (e.g. subfolder other than dot/issues/narration)
        let validURL = tempRoot.appendingPathComponent("2026-11-24-valid-88888888.md")
        let validContent = """
        ---
        id: "88888888-8888-8888-8888-888888888888"
        type: article
        title: "Valid Item"
        source_url: "https://example.com/valid"
        finished_at: 2026-11-24
        status: done
        ---
        Body
        """
        try validContent.write(to: validURL, atomically: true, encoding: .utf8)
        let pastDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: pastDate], ofItemAtPath: validURL.path)

        // Dot-folder (.deepwell/)
        let dotDir = tempRoot.appendingPathComponent(".deepwell", isDirectory: true)
        try FileManager.default.createDirectory(at: dotDir, withIntermediateDirectories: true)
        try validContent.replacingOccurrences(of: "Valid Item", with: "Dot Item")
            .write(to: dotDir.appendingPathComponent("menu.md"), atomically: true, encoding: .utf8)

        // issues/ folder
        let issuesDir = tempRoot.appendingPathComponent("issues/nyer-2026", isDirectory: true)
        try FileManager.default.createDirectory(at: issuesDir, withIntermediateDirectories: true)
        try validContent.replacingOccurrences(of: "Valid Item", with: "Issue Item")
            .write(to: issuesDir.appendingPathComponent("original.md"), atomically: true, encoding: .utf8)

        // *.narration/ folder
        let narrationDir = tempRoot.appendingPathComponent("2026-11-24-valid-88888888.narration", isDirectory: true)
        try FileManager.default.createDirectory(at: narrationDir, withIntermediateDirectories: true)
        try validContent.replacingOccurrences(of: "Valid Item", with: "Narration Item")
            .write(to: narrationDir.appendingPathComponent("script.md"), atomically: true, encoding: .utf8)

        // .icloud stubs (both dot-prefixed and non-dot-prefixed)
        try validContent.write(to: tempRoot.appendingPathComponent(".evicted.md.icloud"), atomically: true, encoding: .utf8)
        try validContent.write(to: tempRoot.appendingPathComponent("stub.md.icloud"), atomically: true, encoding: .utf8)

        // Conflict backup file
        try validContent.replacingOccurrences(of: "Valid Item", with: "Conflict Backup")
            .write(to: tempRoot.appendingPathComponent("2026-11-24-valid-88888888 (conflict 2026-11-24 12-00-00).md"), atomically: true, encoding: .utf8)

        // Dataless and unresolved-conflict files via fileStatusProvider seam
        let datalessURL = tempRoot.appendingPathComponent("dataless.md")
        try validContent.replacingOccurrences(of: "Valid Item", with: "Dataless Item")
            .write(to: datalessURL, atomically: true, encoding: .utf8)

        let conflictedURL = tempRoot.appendingPathComponent("conflicted.md")
        try validContent.replacingOccurrences(of: "Valid Item", with: "Conflicted Item")
            .write(to: conflictedURL, atomically: true, encoding: .utf8)

        let statusProvider = StubFileStatusProvider(statusesByName: [
            "dataless.md": DeepwellFileStatus(isDownloaded: false, hasUnresolvedConflicts: false),
            "conflicted.md": DeepwellFileStatus(isDownloaded: true, hasUnresolvedConflicts: true),
        ])

        let pieces = try DeepwellReader.readAll(
            in: tempRoot,
            siteLists: .default,
            fileStatusProvider: statusProvider
        )
        XCTAssertEqual(pieces.map(\.title), ["Valid Item"])

        // Verify read-only behavior
        let afterContent = try String(contentsOf: validURL, encoding: .utf8)
        let attrs = try FileManager.default.attributesOfItem(atPath: validURL.path)
        XCTAssertEqual(afterContent, validContent)
        XCTAssertEqual(attrs[.modificationDate] as? Date, pastDate)
    }
}

private struct StubFileStatusProvider: DeepwellFileStatusProviding {
    let statusesByName: [String: DeepwellFileStatus]

    func status(for url: URL) -> DeepwellFileStatus {
        statusesByName[url.lastPathComponent] ?? DeepwellFileStatus()
    }
}
