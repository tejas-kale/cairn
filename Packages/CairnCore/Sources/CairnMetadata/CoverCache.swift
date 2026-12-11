import CryptoKit
import Foundation

/// Disk-backed cache for remote cover images stored strictly under `~/Library/Caches/Cairn`.
public actor CoverCache {
    public nonisolated let directoryURL: URL
    private let fetcher: any HTTPFetching
    private let rateLimiter: RateLimiter?
    private let userAgent: String?
    private var inFlight: [URL: Task<Data, Error>] = [:]

    public static func defaultDirectoryURL(fileManager: FileManager = .default) -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? Self.cachesFallback(fileManager)
        return caches.appendingPathComponent("Cairn", isDirectory: true)
    }

    /// Used only when the caches directory cannot be resolved. `homeDirectoryForCurrentUser` is macOS-only.
    private static func cachesFallback(_ fileManager: FileManager) -> URL {
        #if os(macOS)
        return fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        #else
        return fileManager.temporaryDirectory.appendingPathComponent("Library/Caches", isDirectory: true)
        #endif
    }

    public init(
        directoryURL: URL = CoverCache.defaultDirectoryURL(),
        fetcher: any HTTPFetching = URLSessionHTTPFetcher(),
        rateLimiter: RateLimiter? = nil,
        userAgent: String? = RateLimiter.openLibraryUserAgent
    ) {
        self.directoryURL = directoryURL
        self.fetcher = fetcher
        self.rateLimiter = rateLimiter
        self.userAgent = userAgent
    }

    /// Deterministic file URL inside `directoryURL` for a remote cover URL.
    public nonisolated func cacheURL(for remoteURL: URL) -> URL {
        let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let ext = sanitizedExtension(for: remoteURL)
        let filename = ext.isEmpty ? "\(hex).img" : "\(hex).\(ext)"
        return directoryURL.appendingPathComponent(filename, isDirectory: false)
    }

    /// Returns cached bytes on disk if present, without making a network request.
    public func cachedData(for remoteURL: URL) -> Data? {
        let fileURL = cacheURL(for: remoteURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        return try? Data(contentsOf: fileURL)
    }

    /// Returns cached cover bytes or fetches and persists them on a cache miss.
    public func data(for remoteURL: URL) async throws -> Data {
        if let cached = cachedData(for: remoteURL) {
            return cached
        }
        return try await fetchAndCache(remoteURL: remoteURL)
    }

    /// Re-fetches cover bytes from `remoteURL` and overwrites any cached file on disk.
    @discardableResult
    public func refresh(for remoteURL: URL) async throws -> Data {
        try await fetchAndCache(remoteURL: remoteURL)
    }

    private func fetchAndCache(remoteURL: URL) async throws -> Data {
        if let existingTask = inFlight[remoteURL] {
            return try await existingTask.value
        }

        let fileURL = cacheURL(for: remoteURL)
        let fetcher = self.fetcher
        let rateLimiter = self.rateLimiter
        let userAgent = self.userAgent
        let dirURL = self.directoryURL

        let task = Task<Data, Error> {
            if let rateLimiter {
                try await rateLimiter.waitIfNeeded(for: remoteURL)
            }
            var request = URLRequest(url: remoteURL)
            if let userAgent, !userAgent.isEmpty {
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            }
            let (data, response) = try await fetcher.data(for: request)
            guard (200..<300).contains(response.statusCode) else {
                throw MetadataError.httpStatus(response.statusCode)
            }
            guard !data.isEmpty else {
                throw MetadataError.emptyImageData
            }
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return data
        }

        inFlight[remoteURL] = task
        defer { inFlight[remoteURL] = nil }
        return try await task.value
    }

    private nonisolated func sanitizedExtension(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        let allowed = Set(["jpg", "jpeg", "png", "webp", "gif"])
        return allowed.contains(ext) ? ext : ""
    }
}
