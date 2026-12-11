import XCTest
@testable import CairnLibrary
@testable import CairnModel

private struct StubUbiquityContainer: UbiquityContainerResolving {
    let url: URL?
    var isSignedIntoICloud = false
    func containerURL() -> URL? { url }
}

final class LibraryFolderStoreTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cairn-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testResolvesICloudContainerDocumentsWhenAvailable() throws {
        let temp = try makeTempDir()
        let containerRoot = temp.appendingPathComponent("UbiquityContainer", isDirectory: true)
        let fallback = temp.appendingPathComponent("Fallback", isDirectory: true)

        let store = LibraryFolderStore(
            container: StubUbiquityContainer(url: containerRoot),
            localFallback: fallback
        )
        let location = store.resolve()

        XCTAssertEqual(location, .iCloud(containerRoot.appendingPathComponent("Documents", isDirectory: true)))
        XCTAssertTrue(location.isUbiquitous)
        XCTAssertTrue(FileManager.default.fileExists(atPath: location.url.path))
    }

    func testFallsBackToLocalWhenICloudUnavailable() throws {
        let temp = try makeTempDir()
        let fallback = temp.appendingPathComponent("ApplicationSupport/Cairn/Library", isDirectory: true)

        let store = LibraryFolderStore(
            container: StubUbiquityContainer(url: nil),
            localFallback: fallback
        )
        let location = store.resolve()

        XCTAssertEqual(location, .local(fallback))
        XCTAssertFalse(location.isUbiquitous)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fallback.path))
    }

    func testDefaultContainerIDAndFallbackPath() {
        XCTAssertEqual(LibraryFolderStore.containerIdentifier, "iCloud.com.tejaskale.cairn")
        let fallback = LibraryFolderStore.defaultLocalFallback()
        XCTAssertTrue(fallback.path.hasSuffix("Cairn/Library"))
    }

    func testLibraryStoreInitializesSubfoldersAndYAMLFilesWithoutOverwritingExisting() throws {
        let root = try makeTempDir()
        let store = LibraryStore(root: root)
        try store.initializeIfNeeded()

        let fm = FileManager.default
        for type in ItemType.allCases {
            var isDir: ObjCBool = false
            let sub = root.appendingPathComponent(type.folderName, isDirectory: true)
            XCTAssertTrue(fm.fileExists(atPath: sub.path, isDirectory: &isDir) && isDir.boolValue, "Missing \(type.folderName)")
        }
        var isImportsDir: ObjCBool = false
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("Imports").path, isDirectory: &isImportsDir) && isImportsDir.boolValue)

        let cairnYAML = root.appendingPathComponent("Cairn.yaml")
        let queueYAML = root.appendingPathComponent("Queue.yaml")
        XCTAssertTrue(fm.fileExists(atPath: cairnYAML.path))
        XCTAssertTrue(fm.fileExists(atPath: queueYAML.path))

        let decodedConfig = try CairnConfigCodec.decode(try String(contentsOf: cairnYAML, encoding: .utf8))
        XCTAssertEqual(decodedConfig, .default)
        let decodedQueue = try QueueCodec.decode(try String(contentsOf: queueYAML, encoding: .utf8))
        XCTAssertEqual(decodedQueue, [])

        // Customize files, then re-run initializeIfNeeded() -> must NOT overwrite!
        var customConfig = CairnConfig.default
        customConfig.pace.pagesPerDay = 45
        try CairnConfigCodec.encode(customConfig).write(to: cairnYAML, atomically: true, encoding: .utf8)
        let sampleID = UUID()
        try QueueCodec.encode([sampleID]).write(to: queueYAML, atomically: true, encoding: .utf8)

        try store.initializeIfNeeded()

        let reloadedConfig = try CairnConfigCodec.decode(try String(contentsOf: cairnYAML, encoding: .utf8))
        XCTAssertEqual(reloadedConfig.pace.pagesPerDay, 45)
        let reloadedQueue = try QueueCodec.decode(try String(contentsOf: queueYAML, encoding: .utf8))
        XCTAssertEqual(reloadedQueue, [sampleID])
    }

    func testResolveStillUsesLocalFallbackWhenSignedInButContainerMissing() throws {
        let temp = try makeTempDir()
        let fallback = temp.appendingPathComponent("ApplicationSupport/Cairn/Library", isDirectory: true)
        let store = LibraryFolderStore(
            container: StubUbiquityContainer(url: nil, isSignedIntoICloud: true),
            localFallback: fallback
        )

        let location = store.resolve()

        XCTAssertEqual(location, .local(fallback))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fallback.path))
    }

    func testSharedLibraryOpensICloudDocumentsWhenTheContainerIsReady() throws {
        let temp = try makeTempDir()
        let containerRoot = temp.appendingPathComponent("UbiquityContainer", isDirectory: true)
        let fallback = temp.appendingPathComponent("Fallback", isDirectory: true)
        let store = LibraryFolderStore(
            container: StubUbiquityContainer(url: containerRoot, isSignedIntoICloud: true),
            localFallback: fallback
        )

        let availability = store.resolveAvailability()

        let documents = containerRoot.appendingPathComponent("Documents", isDirectory: true)
        XCTAssertEqual(availability, .iCloud(documents))
        XCTAssertEqual(availability.libraryURL, documents)
        XCTAssertEqual(availability.location, .iCloud(documents))
        XCTAssertNil(availability.statusBanner(on: "iPhone"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fallback.path))
    }

    func testSharedLibraryUsesLocalFallbackWhenICloudIsOff() throws {
        let temp = try makeTempDir()
        let fallback = temp.appendingPathComponent("ApplicationSupport/Cairn/Library", isDirectory: true)
        let store = LibraryFolderStore(
            container: StubUbiquityContainer(url: nil),
            localFallback: fallback
        )

        let availability = store.resolveAvailability()

        XCTAssertEqual(availability, .unavailable(fallback))
        XCTAssertEqual(availability.location, .local(fallback))
        XCTAssertEqual(
            availability.statusBanner(on: "iPhone"),
            "iCloud Drive is unavailable. Cairn is using a local library folder on this iPhone."
        )
        XCTAssertEqual(
            availability.statusBanner(on: "Mac"),
            "iCloud Drive is unavailable. Cairn is using a local library folder on this Mac."
        )
        XCTAssertEqual(
            LibraryAvailability.unavailableBanner(on: "Mac"),
            "iCloud Drive is unavailable. Cairn is using a local library folder on this Mac."
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: fallback.path))
    }

    func testSharedLibraryUsesTheV1BannerAndLocalFolderWhileTheContainerIsStillDownloading() throws {
        let temp = try makeTempDir()
        let fallback = temp.appendingPathComponent("ApplicationSupport/Cairn/Library", isDirectory: true)
        let store = LibraryFolderStore(
            container: StubUbiquityContainer(url: nil, isSignedIntoICloud: true),
            localFallback: fallback
        )

        let availability = store.resolveAvailability()

        XCTAssertEqual(availability, .downloading(fallback))
        XCTAssertEqual(availability.libraryURL, fallback)
        XCTAssertEqual(availability.location, .local(fallback))
        XCTAssertEqual(
            availability.statusBanner(on: "iPhone"),
            "iCloud Drive is unavailable. Cairn is using a local library folder on this iPhone."
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: fallback.path))
    }

    func testFixedFolderStaysTheStoredLibraryAndShowsNoICloudBanner() throws {
        let folder = try makeTempDir()
        let store = LibraryFolderStore(folder: folder)

        let availability = store.resolveAvailability()

        XCTAssertEqual(availability, .fixed(folder))
        XCTAssertEqual(availability.location, .fixed(folder))
        XCTAssertNil(availability.statusBanner(on: "iPhone"))
        XCTAssertNil(availability.statusBanner(on: "Mac"))
        XCTAssertEqual(store.resolve(), .fixed(folder))
    }
}
