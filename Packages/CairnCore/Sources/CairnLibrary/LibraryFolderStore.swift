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

    public var libraryURL: URL {
        switch self {
        case .iCloud(let url), .unavailable(let url), .downloading(let url): url
        }
    }

    /// The v1 library banner for this state. `device` is the word in the unavailable sentence, such as "iPhone".
    public func statusBanner(on device: String) -> String? {
        switch self {
        case .iCloud:
            nil
        case .unavailable, .downloading:
            "iCloud Drive is unavailable. Cairn is using a local library folder on this \(device)."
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
        if container == nil, let existing = location { return existing }
        let fm = FileManager.default
        let loc: LibraryLocation
        if let root = container?.containerURL() {
            let docs = root.appendingPathComponent("Documents", isDirectory: true)
            do {
                try fm.createDirectory(at: docs, withIntermediateDirectories: true)
                loc = .iCloud(docs)
            } catch {
                loc = .local(localFallback)
            }
        } else {
            loc = .local(localFallback)
        }
        if case .local(let u) = loc {
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        }
        lock.lock()
        resolved = loc
        lock.unlock()
        return loc
    }

    public var location: LibraryLocation? {
        lock.lock()
        defer { lock.unlock() }
        return resolved
    }

    /// Resolves the shared library for the iPhone. A signed-in account with no container yet reports
    /// `.downloading` and opens the local fallback, the same library the v1 banner describes.
    public func resolveAvailability() -> LibraryAvailability {
        if container == nil, let existing = location {
            // `init(folder:)` stores `.fixed` and a nil container. That is a chosen folder, not iCloud
            // being off. The phone uses `SystemUbiquityContainer` and does not take this branch.
            // `.unavailable` is the case that still names the folder.
            return .unavailable(existing.url)
        }
        let fm = FileManager.default
        if let root = container?.containerURL() {
            let docs = root.appendingPathComponent("Documents", isDirectory: true)
            do {
                try fm.createDirectory(at: docs, withIntermediateDirectories: true)
                remember(.iCloud(docs))
                return .iCloud(docs)
            } catch {
                let local = ensureLocal(fm)
                remember(.local(local))
                return .unavailable(local)
            }
        }
        if container?.isSignedIntoICloud == true {
            let local = ensureLocal(fm)
            remember(.local(local))
            return .downloading(local)
        }
        let local = ensureLocal(fm)
        remember(.local(local))
        return .unavailable(local)
    }

    public var state: LibraryFolderState {
        location.map { .available($0.url) } ?? .resolving
    }

    private func remember(_ location: LibraryLocation) {
        lock.lock()
        resolved = location
        lock.unlock()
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
