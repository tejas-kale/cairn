import Foundation

/// Enforces per-host minimum request intervals across concurrent callers.
public actor RateLimiter {
    /// Identifying User-Agent sent to Open Library (and other polite APIs).
    public static let openLibraryUserAgent = "Cairn/1.0 (personal macOS app)"
    /// Minimum spacing for Open Library (~2.85 req/s, under the 3 req/s identified limit).
    public static let defaultOpenLibraryInterval: Duration = .milliseconds(350)

    private var nextAllowedByHost: [String: ContinuousClock.Instant] = [:]
    private let intervalsByHost: [String: Duration]
    private let defaultInterval: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        minimumIntervalsByHost: [String: Duration] = ["openlibrary.org": RateLimiter.defaultOpenLibraryInterval],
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
