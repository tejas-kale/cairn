import Foundation

/// Enforces per-host minimum request intervals across concurrent callers.
public actor RateLimiter {
    /// Identifying User-Agent sent to Open Library (and other polite APIs).
    public static let openLibraryUserAgent = "Cairn/1.0 (personal macOS app)"
    /// Identifying User-Agent required by MusicBrainz API rate-limiting policy.
    public static let musicBrainzUserAgent = "Cairn/1.0 (https://github.com/tejas-kale/cairn)"
    /// Minimum spacing for Open Library (~2.85 req/s, under the 3 req/s identified limit).
    public static let defaultOpenLibraryInterval: Duration = .milliseconds(350)
    /// Minimum spacing for MusicBrainz (strictly under the 1 req/s limit).
    public static let defaultMusicBrainzInterval: Duration = .milliseconds(1100)
    /// Minimum spacing for iTunes Search API (~19 req/min, under the ~20 req/min limit).
    public static let defaultITunesInterval: Duration = .milliseconds(3100)

    /// Minimum spacing for TMDB (20 req/s, under its ~40 req/s limit), so a backfill cannot flood it.
    public static let defaultTMDBInterval: Duration = .milliseconds(50)

    public static let defaultMinimumIntervalsByHost: [String: Duration] = [
        "openlibrary.org": defaultOpenLibraryInterval,
        "musicbrainz.org": defaultMusicBrainzInterval,
        "itunes.apple.com": defaultITunesInterval,
        "api.themoviedb.org": defaultTMDBInterval,
    ]

    private var nextAllowedByHost: [String: ContinuousClock.Instant] = [:]
    private let intervalsByHost: [String: Duration]
    private let defaultInterval: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        minimumIntervalsByHost: [String: Duration] = RateLimiter.defaultMinimumIntervalsByHost,
        defaultInterval: Duration = .zero,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        var normalized: [String: Duration] = [:]
        for (host, interval) in minimumIntervalsByHost {
            normalized[host.lowercased()] = interval
        }
        self.intervalsByHost = normalized
        self.defaultInterval = defaultInterval
        self.now = now
        self.sleep = sleep
    }

    /// Waits until the minimum interval for `host` has elapsed since the previous scheduled slot.
    public func waitIfNeeded(for host: String) async throws {
        let key = host.lowercased()
        let interval = intervalsByHost[key] ?? defaultInterval
        guard interval > .zero else { return }

        let current = now()
        let scheduled: ContinuousClock.Instant
        if let nextAllowed = nextAllowedByHost[key], nextAllowed > current {
            scheduled = nextAllowed
            nextAllowedByHost[key] = nextAllowed.advanced(by: interval)
        } else {
            scheduled = current
            nextAllowedByHost[key] = current.advanced(by: interval)
        }

        if scheduled > current {
            try await sleep(current.duration(to: scheduled))
        }
    }

    /// Waits if `url` specifies a host that has a configured minimum interval.
    public func waitIfNeeded(for url: URL) async throws {
        guard let host = url.host else { return }
        try await waitIfNeeded(for: host)
    }
}
