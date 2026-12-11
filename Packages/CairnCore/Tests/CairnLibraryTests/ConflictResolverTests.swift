import XCTest
@testable import CairnLibrary
@testable import CairnModel

private final class StubConflictVersion: ConflictVersionRepresentable {
    let url: URL
    let modificationDate: Date?
    private(set) var isResolved = false

    init(url: URL, modificationDate: Date?) {
        self.url = url
        self.modificationDate = modificationDate
    }

    func markResolved() {
        isResolved = true
    }
}

private final class StubFileVersionProvider: FileVersionProviding {
    let currentDate: Date?
    let versions: [StubConflictVersion]
    private(set) var removedOtherVersions = false

    init(currentDate: Date?, versions: [StubConflictVersion]) {
        self.currentDate = currentDate
        self.versions = versions
    }

    func currentModificationDate(at url: URL) -> Date? { currentDate }
    func unresolvedConflictVersions(at url: URL) -> [ConflictVersionRepresentable] { versions }
    func removeOtherVersions(at url: URL) throws { removedOtherVersions = true }
}

final class ConflictResolverTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testNoConflictsReturnsEmptyOutcome() throws {
        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("Dune (1965).md")
        try "current".write(to: file, atomically: true, encoding: .utf8)

        let provider = StubFileVersionProvider(currentDate: Date(), versions: [])
        let outcome = try ConflictResolver.resolve(file, versionProvider: provider, timeZone: utc)

        XCTAssertEqual(outcome.versionsResolved, 0)
        XCTAssertEqual(outcome.conflictFilesCreated, [])
        XCTAssertFalse(outcome.replacedCurrent)
        XCTAssertFalse(provider.removedOtherVersions)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "current")
    }

    func testCurrentNewerThanConflictKeepsCurrentAndSavesOlderAsConflictFile() throws {
        let dir = try makeTempDir()
        let staging = try makeTempDir()
        let currentURL = dir.appendingPathComponent("Dune (1965).md")
        try "current newer content".write(to: currentURL, atomically: true, encoding: .utf8)

        let olderURL = staging.appendingPathComponent("conflict1.md")
        try "older conflict content".write(to: olderURL, atomically: true, encoding: .utf8)

        let tCurrent = Date(timeIntervalSince1970: 1_795_522_000) // 2026-11-24 12:06:40 UTC
        let tOlder = Date(timeIntervalSince1970: 1_795_521_600)   // 2026-11-24 12:00:00 UTC

        let v1 = StubConflictVersion(url: olderURL, modificationDate: tOlder)
        let provider = StubFileVersionProvider(currentDate: tCurrent, versions: [v1])

        let outcome = try ConflictResolver.resolve(currentURL, versionProvider: provider, timeZone: utc)

        XCTAssertEqual(outcome.versionsResolved, 1)
        XCTAssertFalse(outcome.replacedCurrent)
        XCTAssertEqual(outcome.conflictFilesCreated.count, 1)
        XCTAssertEqual(outcome.conflictFilesCreated[0].lastPathComponent, "Dune (1965) (conflict 2026-11-24 12-00-00).md")
        XCTAssertEqual(try String(contentsOf: currentURL, encoding: .utf8), "current newer content")
        XCTAssertEqual(try String(contentsOf: outcome.conflictFilesCreated[0], encoding: .utf8), "older conflict content")
        XCTAssertTrue(v1.isResolved)
        XCTAssertTrue(provider.removedOtherVersions)
    }

    func testConflictNewerThanCurrentPromotesConflictAndSavesOlderCurrent() throws {
        let dir = try makeTempDir()
        let staging = try makeTempDir()
        let currentURL = dir.appendingPathComponent("Dune (1965).md")
        try "older current content".write(to: currentURL, atomically: true, encoding: .utf8)

        let newerURL = staging.appendingPathComponent("winner.md")
        try "newer conflict content".write(to: newerURL, atomically: true, encoding: .utf8)

        let oldestURL = staging.appendingPathComponent("oldest.md")
        try "oldest conflict content".write(to: oldestURL, atomically: true, encoding: .utf8)

        let tOldest = Date(timeIntervalSince1970: 1_795_521_000)  // 2026-11-24 11:50:00 UTC
        let tCurrent = Date(timeIntervalSince1970: 1_795_521_600) // 2026-11-24 12:00:00 UTC
        let tNewer = Date(timeIntervalSince1970: 1_795_522_200)   // 2026-11-24 12:10:00 UTC

        let vOldest = StubConflictVersion(url: oldestURL, modificationDate: tOldest)
        let vNewer = StubConflictVersion(url: newerURL, modificationDate: tNewer)
        let provider = StubFileVersionProvider(currentDate: tCurrent, versions: [vOldest, vNewer])

        let outcome = try ConflictResolver.resolve(currentURL, versionProvider: provider, timeZone: utc)

        XCTAssertEqual(outcome.versionsResolved, 2)
        XCTAssertTrue(outcome.replacedCurrent)
        XCTAssertEqual(try String(contentsOf: currentURL, encoding: .utf8), "newer conflict content")

        let savedNames = Set(outcome.conflictFilesCreated.map(\.lastPathComponent))
        XCTAssertEqual(savedNames, [
            "Dune (1965) (conflict 2026-11-24 12-00-00).md",
            "Dune (1965) (conflict 2026-11-24 11-50-00).md",
        ])
        XCTAssertEqual(
            try String(contentsOf: dir.appendingPathComponent("Dune (1965) (conflict 2026-11-24 12-00-00).md"), encoding: .utf8),
            "older current content"
        )
        XCTAssertEqual(
            try String(contentsOf: dir.appendingPathComponent("Dune (1965) (conflict 2026-11-24 11-50-00).md"), encoding: .utf8),
            "oldest conflict content"
        )
        XCTAssertTrue(vOldest.isResolved)
        XCTAssertTrue(vNewer.isResolved)
        XCTAssertTrue(provider.removedOtherVersions)
    }

    func testItemConflictIsMergedInPlaceWithoutAConflictCopy() throws {
        let dir = try makeTempDir()
        let staging = try makeTempDir()
        let currentURL = dir.appendingPathComponent("Middlemarch (1871).md")
        let id = UUID()

        func book(page: Int, rating: Rating?) -> String {
            FrontmatterCodec.encode(ItemDocument(item: Item(
                id: id,
                type: .book,
                title: "Middlemarch",
                length: ItemLength(value: 796, unit: .pages),
                added: CalendarDate(year: 2026, month: 11, day: 1),
                rating: rating,
                attempts: [Attempt(start: .day(CalendarDate(year: 2026, month: 11, day: 20)), progress: .page(page))]
            )))
        }

        // The phone logged page 312 later; the Mac rated the book earlier while on page 340.
        try book(page: 312, rating: nil).write(to: currentURL, atomically: true, encoding: .utf8)
        let macURL = staging.appendingPathComponent("mac.md")
        try book(page: 340, rating: Rating(value: 4)).write(to: macURL, atomically: true, encoding: .utf8)

        let mac = StubConflictVersion(url: macURL, modificationDate: Date(timeIntervalSince1970: 1_795_521_600))
        let provider = StubFileVersionProvider(currentDate: Date(timeIntervalSince1970: 1_795_522_200), versions: [mac])

        let outcome = try ConflictResolver.resolve(currentURL, versionProvider: provider, timeZone: utc)

        let resolved = try FrontmatterCodec.decode(String(contentsOf: currentURL, encoding: .utf8)).item
        XCTAssertEqual(resolved.openAttempt?.progress, .page(340))
        XCTAssertEqual(resolved.rating, Rating(value: 4))
        XCTAssertEqual(outcome.conflictFilesCreated, [])
        XCTAssertEqual(outcome.versionsResolved, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["Middlemarch (1871).md"])
        XCTAssertTrue(mac.isResolved)
        XCTAssertTrue(provider.removedOtherVersions)
    }

    func testSameSecondConflictsGetUniqueNumericSuffixes() throws {
        let dir = try makeTempDir()
        let staging = try makeTempDir()
        let currentURL = dir.appendingPathComponent("Heat (1995).md")
        try "current".write(to: currentURL, atomically: true, encoding: .utf8)

        let c1 = staging.appendingPathComponent("c1.md")
        let c2 = staging.appendingPathComponent("c2.md")
        try "first".write(to: c1, atomically: true, encoding: .utf8)
        try "second".write(to: c2, atomically: true, encoding: .utf8)

        let tCurrent = Date(timeIntervalSince1970: 1_795_522_000)
        let tSame = Date(timeIntervalSince1970: 1_795_521_600) // 2026-11-24 12:00:00 UTC

        let v1 = StubConflictVersion(url: c1, modificationDate: tSame)
        let v2 = StubConflictVersion(url: c2, modificationDate: tSame)
        let provider = StubFileVersionProvider(currentDate: tCurrent, versions: [v1, v2])

        let outcome = try ConflictResolver.resolve(currentURL, versionProvider: provider, timeZone: utc)
        XCTAssertEqual(outcome.conflictFilesCreated.map(\.lastPathComponent), [
            "Heat (1995) (conflict 2026-11-24 12-00-00).md",
            "Heat (1995) (conflict 2026-11-24 12-00-00) 2.md",
        ])
    }
}
