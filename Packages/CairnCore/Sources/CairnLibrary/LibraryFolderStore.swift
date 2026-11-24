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
}

public struct SystemUbiquityContainer: UbiquityContainerResolving {
    public let identifier: String

    public init(identifier: String = LibraryFolderStore.containerIdentifier) {
        self.identifier = identifier
    }

    public func containerURL() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: identifier)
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

    public var state: LibraryFolderState {
        location.map { .available($0.url) } ?? .resolving
    }

    public enum AccessError: Error { case folderNotAvailable }

    public func withAccess<T>(_ body: (URL) throws -> T) throws -> T {
        guard let url = location?.url else { throw AccessError.folderNotAvailable }
        return try body(url)
    }
}
