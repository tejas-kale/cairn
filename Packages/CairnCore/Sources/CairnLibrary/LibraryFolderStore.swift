import Foundation

/// Where Cairn's library lives on this Mac.
public enum LibraryLocation: Hashable, Sendable {
    /// `Documents/` inside Cairn's public iCloud container (`iCloud Drive › Cairn`).
    case iCloud(URL)
    /// Local fallback (`~/Library/Application Support/Cairn/Library`) when iCloud is unavailable.
    case local(URL)
    /// A fixed folder (used in tests and tools).
    case fixed(URL)

    public var url: URL {
        switch self {
        case .iCloud(let u), .local(let u), .fixed(let u): u
        }
    }

    public var isUbiquitous: Bool {
        if case .iCloud = self { true } else { false }
    }
}

public enum LibraryFolderState: Equatable {
    case resolving
    case available(URL)
}

/// Seam over `FileManager.url(forUbiquityContainerIdentifier:)`, which blocks and must run off the main thread.
public protocol UbiquityContainerResolving: Sendable {
    func containerURL() -> URL?
    /// True when this device is signed into iCloud. A nil container while signed in means the container is still downloading.
    var isSignedIntoICloud: Bool { get }
}

extension UbiquityContainerResolving {
    public var isSignedIntoICloud: Bool { false }
}

public struct SystemUbiquityContainer: UbiquityContainerResolving {
    public let identifier: String

    public init(identifier: String = LibraryFolderStore.containerIdentifier) {
        self.identifier = identifier
    }

    public var isSignedIntoICloud: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    public func containerURL() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: identifier)
    }
}

/// How the iPhone opens the shared library. Unlike `LibraryFolderStore.resolve()`, a signed-in
/// account whose container is not ready yet is `.downloading`: the v1 local library is shown, and the
/// phone keeps trying until iCloud Drive › Cairn can be opened.
public enum LibraryAvailability: Equatable, Sendable {
    /// `Documents/` inside iCloud Drive › Cairn.
    case iCloud(URL)
    /// iCloud Drive is off. The URL is the local fallback folder.
    case unavailable(URL)
    /// Signed into iCloud, but the Cairn container is still downloading. The URL is the local fallback.
    case downloading(URL)
    /// A folder chosen up front (`LibraryFolderStore(folder:)`). Not an iCloud outage.
    case fixed(URL)

    public var libraryURL: URL {
        switch self {
        case .iCloud(let url), .unavailable(let url), .downloading(let url), .fixed(let url): url
        }
    }

    /// The library `resolve()` would return for this opening, so callers do not rebuild it.
    public var location: LibraryLocation {
        switch self {
        case .iCloud(let url): .iCloud(url)
        case .unavailable(let url), .downloading(let url): .local(url)
        case .fixed(let url): .fixed(url)
        }
    }

    /// The v1 sentence for a local library while iCloud Drive cannot be opened.
    /// `device` is the word in that sentence, such as "Mac" or "iPhone".
    public static func unavailableBanner(on device: String) -> String {
        "iCloud Drive is unavailable. Cairn is using a local library folder on this \(device)."
    }

    /// The v1 library banner for this state, or nil when the shared library is already open.
    public func statusBanner(on device: String) -> String? {
        switch self {
        case .iCloud, .fixed:
            nil
        case .unavailable, .downloading:
            Self.unavailableBanner(on: device)
        }
    }
}

/// Resolves Cairn's library root (`iCloud Drive › Cairn` or local Application Support fallback).
public final class LibraryFolderStore: @unchecked Sendable {
    public static let containerIdentifier = "iCloud.com.tejaskale.cairn"

    private let container: UbiquityContainerResolving?
    public let localFallback: URL
    private let lock = NSLock()
    private var resolved: LibraryLocation?

    public init(
        container: UbiquityContainerResolving = SystemUbiquityContainer(),
        localFallback: URL = LibraryFolderStore.defaultLocalFallback()
    ) {
        self.container = container
        self.localFallback = localFallback
    }

    public init(folder: URL) {
        self.container = nil
        self.localFallback = folder
        self.resolved = .fixed(folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `~/Library/Application Support/Cairn/Library` (inside the sandbox container in the app).
    public static func defaultLocalFallback(fileManager fm: FileManager = .default) -> URL {
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return support.appendingPathComponent("Cairn/Library", isDirectory: true)
    }

    /// Resolves the library container off the main thread, creating `Documents/` or `localFallback` if needed.
    @discardableResult
    public func resolve() -> LibraryLocation {
        switch resolveFolder() {
        case .stored(let existing):
            return existing
        case .iCloud(let url):
            return remember(.iCloud(url))
        case .containerMissing(let url), .documentsUnavailable(let url):
            return remember(.local(url))
        }
    }

    public var location: LibraryLocation? {
        lock.lock()
        defer { lock.unlock() }
        return resolved
    }

    /// Resolves the shared library for the iPhone. A signed-in account with no container yet reports
    /// `.downloading` and opens the local fallback, the same library the v1 banner describes.
    /// A fixed folder stays `.fixed` and does not show the iCloud-unavailable banner.
    public func resolveAvailability() -> LibraryAvailability {
        switch resolveFolder() {
        case .stored(.fixed(let url)):
            return .fixed(url)
        case .stored(.iCloud(let url)):
            return .iCloud(url)
        case .stored(.local(let url)):
            return .unavailable(url)
        case .iCloud(let url):
            remember(.iCloud(url))
            return .iCloud(url)
        case .documentsUnavailable(let url):
            remember(.local(url))
            return .unavailable(url)
        case .containerMissing(let url):
            remember(.local(url))
            if container?.isSignedIntoICloud == true {
                return .downloading(url)
            }
            return .unavailable(url)
        }
    }

    /// One resolution for `resolve()` and `resolveAvailability()`.
    /// `.stored` is the fixed folder from `init(folder:)`, returned without creating another directory.
    private enum ResolvedFolder {
        case stored(LibraryLocation)
        case iCloud(URL)
        case containerMissing(URL)
        case documentsUnavailable(URL)
    }

    private func resolveFolder() -> ResolvedFolder {
        if container == nil, let existing = location {
            return .stored(existing)
        }
        let fm = FileManager.default
        if let root = container?.containerURL() {
            let docs = root.appendingPathComponent("Documents", isDirectory: true)
            do {
                try fm.createDirectory(at: docs, withIntermediateDirectories: true)
                return .iCloud(docs)
            } catch {
                return .documentsUnavailable(ensureLocal(fm))
            }
        }
        return .containerMissing(ensureLocal(fm))
    }

    public var state: LibraryFolderState {
        location.map { .available($0.url) } ?? .resolving
    }

    @discardableResult
    private func remember(_ location: LibraryLocation) -> LibraryLocation {
        lock.lock()
        resolved = location
        lock.unlock()
        return location
    }

    private func ensureLocal(_ fm: FileManager) -> URL {
        try? fm.createDirectory(at: localFallback, withIntermediateDirectories: true)
        return localFallback
    }

    public enum AccessError: Error { case folderNotAvailable }

    public func withAccess<T>(_ body: (URL) throws -> T) throws -> T {
        guard let url = location?.url else { throw AccessError.folderNotAvailable }
        return try body(url)
    }
}
