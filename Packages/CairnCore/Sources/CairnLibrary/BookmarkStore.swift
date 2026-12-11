import Darwin
import Foundation

/// Keys for security-scoped folder bookmarks stored in `UserDefaults` (spec §4, §11).
public enum FolderBookmarkKey: String, CaseIterable, Sendable {
    case clippings = "clippingsFolderBookmark"
    case deepwell = "deepwellFolderBookmark"
}

/// The resolved URL for a user-selected or default external folder.
public struct ResolvedBookmark: Equatable, Sendable {
    public let url: URL
    public let isCustomBookmark: Bool
    public let isSecurityScoped: Bool

    public init(url: URL, isCustomBookmark: Bool, isSecurityScoped: Bool) {
        self.url = url
        self.isCustomBookmark = isCustomBookmark
        self.isSecurityScoped = isSecurityScoped
    }

    /// Starts security-scoped access when needed; call `stop()` (or let the token deallocate) when done.
    public func startAccessing() -> SecurityScopedAccess {
        SecurityScopedAccess(url: url, isSecurityScoped: isSecurityScoped)
    }
}

/// RAII token holding active security-scoped resource access for a folder URL.
public final class SecurityScopedAccess: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var didStart: Bool

    init(url: URL, isSecurityScoped: Bool) {
        self.url = url
        self.didStart = isSecurityScoped ? url.startAccessingSecurityScopedResource() : false
    }

    public func stop() {
        lock.lock()
        let shouldStop = didStart
        didStart = false
        lock.unlock()
        if shouldStop {
            url.stopAccessingSecurityScopedResource()
        }
    }

    deinit {
        stop()
    }
}

/// Persists and resolves macOS security-scoped folder bookmarks in `UserDefaults` (spec §11).
public final class BookmarkStore: @unchecked Sendable {
    private let defaults: UserDefaults
    public let defaultClippingsURL: URL
    public let defaultDeepwellURL: URL?

    public init(
        defaults: UserDefaults = .standard,
        defaultClippingsURL: URL = BookmarkStore.makeDefaultClippingsURL(),
        defaultDeepwellURL: URL? = nil
    ) {
        self.defaults = defaults
        self.defaultClippingsURL = defaultClippingsURL
        self.defaultDeepwellURL = defaultDeepwellURL
    }

    /// Default Clippings folder path (`~/Documents/03 Resources/Clippings`, spec §8, §11).
    public static func makeDefaultClippingsURL() -> URL {
        realUserHomeDirectory()
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("03 Resources", isDirectory: true)
            .appendingPathComponent("Clippings", isDirectory: true)
    }

    /// Default iCloud Drive › Deepwell Documents path (`~/Library/Mobile Documents/iCloud~com~tejaskale~deepwell/Documents`).
    public static func makeDefaultDeepwellURL() -> URL {
        realUserHomeDirectory()
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Mobile Documents", isDirectory: true)
            .appendingPathComponent("iCloud~com~tejaskale~deepwell", isDirectory: true)
            .appendingPathComponent("Documents", isDirectory: true)
    }

    private static func realUserHomeDirectory() -> URL {
        if let pw = getpwuid(getuid()), let homeCStr = pw.pointee.pw_dir {
            let path = String(cString: homeCStr)
            if !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser
        #else
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        #endif
    }

    public func hasCustomBookmark(for key: FolderBookmarkKey) -> Bool {
        defaults.data(forKey: key.rawValue) != nil
    }

    public func saveBookmark(for url: URL, key: FolderBookmarkKey) throws {
        let data = try url.bookmarkData(
            options: Self.bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(data, forKey: key.rawValue)
    }

    public func clearBookmark(for key: FolderBookmarkKey) {
        defaults.removeObject(forKey: key.rawValue)
    }

    /// Resolves a stored security-scoped bookmark, or falls back to the default path when available.
    public func resolve(_ key: FolderBookmarkKey) -> ResolvedBookmark? {
        if let data = defaults.data(forKey: key.rawValue) {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: Self.bookmarkResolutionOptions,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                if isStale,
                   let refreshed = try? url.bookmarkData(
                       options: Self.bookmarkCreationOptions,
                       includingResourceValuesForKeys: nil,
                       relativeTo: nil
                   ) {
                    defaults.set(refreshed, forKey: key.rawValue)
                }
                return ResolvedBookmark(url: url, isCustomBookmark: true, isSecurityScoped: Self.bookmarksAreSecurityScoped)
            }
        }

        switch key {
        case .clippings:
            return ResolvedBookmark(url: defaultClippingsURL, isCustomBookmark: false, isSecurityScoped: false)
        case .deepwell:
            return defaultDeepwellURL.map {
                ResolvedBookmark(url: $0, isCustomBookmark: false, isSecurityScoped: false)
            }
        }
    }

    public func resolveClippings() -> ResolvedBookmark {
        resolve(.clippings) ?? ResolvedBookmark(
            url: defaultClippingsURL,
            isCustomBookmark: false,
            isSecurityScoped: false
        )
    }

    public func resolveDeepwell() -> ResolvedBookmark? {
        resolve(.deepwell)
    }

#if os(macOS)
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = .withSecurityScope
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
    private static let bookmarksAreSecurityScoped = true
#else
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = []
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = []
    private static let bookmarksAreSecurityScoped = false
#endif
}
