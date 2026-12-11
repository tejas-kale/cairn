import XCTest
@testable import CairnLibrary

final class BookmarkStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tempRoot: URL!

    override func setUpWithError() throws {
        suiteName = "com.tejaskale.cairn.tests.bookmark.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("BookmarkStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testDefaultClippingsPathAndEmptyDeepwellWhenNoBookmarkStored() {
        let store = BookmarkStore(defaults: defaults)

        XCTAssertFalse(store.hasCustomBookmark(for: .clippings))
        XCTAssertFalse(store.hasCustomBookmark(for: .deepwell))

        let resolvedClippings = store.resolveClippings()
        XCTAssertFalse(resolvedClippings.isCustomBookmark)
        XCTAssertFalse(resolvedClippings.isSecurityScoped)
        XCTAssertTrue(resolvedClippings.url.path.hasSuffix("/Documents/03 Resources/Clippings"))

        XCTAssertNil(store.resolve(.deepwell))
    }

    func testSaveResolveAndClearSecurityScopedBookmark() throws {
        let customClippings = tempRoot.appendingPathComponent("MyClippings", isDirectory: true)
        try FileManager.default.createDirectory(at: customClippings, withIntermediateDirectories: true)

        let defaultFallback = tempRoot.appendingPathComponent("DefaultClippings", isDirectory: true)
        let store = BookmarkStore(defaults: defaults, defaultClippingsURL: defaultFallback)

        try store.saveBookmark(for: customClippings, key: .clippings)
        XCTAssertTrue(store.hasCustomBookmark(for: .clippings))
        XCTAssertNotNil(defaults.data(forKey: "clippingsFolderBookmark"))

        let resolved = store.resolveClippings()
        XCTAssertTrue(resolved.isCustomBookmark)
        #if os(macOS)
        XCTAssertTrue(resolved.isSecurityScoped)
        #else
        XCTAssertFalse(resolved.isSecurityScoped)
        #endif
        XCTAssertEqual(resolved.url.resolvingSymlinksInPath().path, customClippings.resolvingSymlinksInPath().path)

        store.clearBookmark(for: .clippings)
        XCTAssertFalse(store.hasCustomBookmark(for: .clippings))
        let afterClear = store.resolveClippings()
        XCTAssertFalse(afterClear.isCustomBookmark)
        XCTAssertEqual(afterClear.url, defaultFallback)
    }

    func testDeepwellBookmarkSlotPersistsIndependently() throws {
        let customDeepwell = tempRoot.appendingPathComponent("DeepwellLib", isDirectory: true)
        try FileManager.default.createDirectory(at: customDeepwell, withIntermediateDirectories: true)

        let store = BookmarkStore(defaults: defaults)
        try store.saveBookmark(for: customDeepwell, key: .deepwell)

        XCTAssertTrue(store.hasCustomBookmark(for: .deepwell))
        XCTAssertFalse(store.hasCustomBookmark(for: .clippings))
        XCTAssertNotNil(defaults.data(forKey: "deepwellFolderBookmark"))

        let resolved = try XCTUnwrap(store.resolve(.deepwell))
        XCTAssertTrue(resolved.isCustomBookmark)
        XCTAssertEqual(resolved.url.resolvingSymlinksInPath().path, customDeepwell.resolvingSymlinksInPath().path)

        let viaHelper = try XCTUnwrap(store.resolveDeepwell())
        XCTAssertEqual(viaHelper, resolved)
    }

    func testDefaultDeepwellURLPointsToDeepwellICloudDocuments() {
        let defaultURL = BookmarkStore.makeDefaultDeepwellURL()
        XCTAssertTrue(defaultURL.path.hasSuffix("/Library/Mobile Documents/iCloud~com~tejaskale~deepwell/Documents"))
    }
}
