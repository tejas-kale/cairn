import XCTest
@testable import CairnMetadata

final class CoverCacheTests: XCTestCase {
    private var tempCacheDir: URL!
    private var tempLibraryDir: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CairnCoverCacheTests-\(UUID().uuidString)", isDirectory: true)
        tempCacheDir = base.appendingPathComponent("Cache", isDirectory: true)
        tempLibraryDir = base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: tempLibraryDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let parent = tempCacheDir?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: parent)
        }
    }

    func testDefaultDirectoryIsUnderCachesCairn() {
        let defaultDir = CoverCache.defaultDirectoryURL()
        XCTAssertTrue(defaultDir.path.hasSuffix("/Library/Caches/Cairn"))
    }

    func testWritesOnlyInsideCacheDirectoryReturnsCachedBytesAndRebuildsWhenDeleted() async throws {
        let coverURL = URL(string: "https://covers.openlibrary.org/b/id/8231856-M.jpg")!
        let firstBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01])
        let secondBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x02])
        let counter = FetchCounter()

        let mock = MockHTTPFetcher { request in
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "User-Agent"),
                RateLimiter.openLibraryUserAgent
            )
            let count = counter.increment()
            let payload = count == 1 ? firstBytes : secondBytes
            return (payload, MockHTTPFetcher.okResponse(url: request.url!))
        }

        let cache = CoverCache(directoryURL: tempCacheDir, fetcher: mock)

        // 1. Cache miss fetches and writes inside tempCacheDir
        let data1 = try await cache.data(for: coverURL)
        XCTAssertEqual(data1, firstBytes)
        XCTAssertEqual(mock.recordedRequests.count, 1)

        let cachedFileURL = cache.cacheURL(for: coverURL)
        XCTAssertTrue(cachedFileURL.path.hasPrefix(tempCacheDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachedFileURL.path))
        let libraryContents = try FileManager.default.contentsOfDirectory(atPath: tempLibraryDir.path)
        XCTAssertTrue(libraryContents.isEmpty)

        // 2. Cache hit returns cached bytes without another HTTP request
        let data2 = try await cache.data(for: coverURL)
        XCTAssertEqual(data2, firstBytes)
        XCTAssertEqual(mock.recordedRequests.count, 1)

        // 3. Delete cached file -> next call refetches and rebuilds the file
        try FileManager.default.removeItem(at: cachedFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cachedFileURL.path))

        let data3 = try await cache.data(for: coverURL)
        XCTAssertEqual(data3, secondBytes)
        XCTAssertEqual(mock.recordedRequests.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cachedFileURL.path))
    }

    func testRefreshOverwritesExistingCachedBytes() async throws {
        let posterURL = URL(string: "https://image.tmdb.org/t/p/w342/edv5CZvWj09upOsy2Y6IwDhK8bt.jpg")!
        let firstBytes = Data([0x01, 0x02, 0x03])
        let secondBytes = Data([0x04, 0x05, 0x06])
        let counter = FetchCounter()

        let mock = MockHTTPFetcher { request in
            let payload = counter.increment() == 1 ? firstBytes : secondBytes
            return (payload, MockHTTPFetcher.okResponse(url: request.url!))
        }

        let cache = CoverCache(directoryURL: tempCacheDir, fetcher: mock)
        let initial = try await cache.data(for: posterURL)
        XCTAssertEqual(initial, firstBytes)

        let refreshed = try await cache.refresh(for: posterURL)
        XCTAssertEqual(refreshed, secondBytes)
        let cached = await cache.cachedData(for: posterURL)
        XCTAssertEqual(cached, secondBytes)
        XCTAssertEqual(mock.recordedRequests.count, 2)
    }

    func testDeterministicCacheKeyForSameURL() async {
        let cache = CoverCache(directoryURL: tempCacheDir)
        let url = URL(string: "https://covers.openlibrary.org/b/olid/OL7353617M-M.jpg")!
        let path1 = cache.cacheURL(for: url)
        let path2 = cache.cacheURL(for: url)
        XCTAssertEqual(path1, path2)
        XCTAssertFalse(path1.lastPathComponent.contains(":"))
        XCTAssertFalse(path1.lastPathComponent.contains("/"))
    }
}

private final class FetchCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
