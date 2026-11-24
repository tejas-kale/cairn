import XCTest
@testable import CairnMetadata

final class RateLimiterTests: XCTestCase {
    func testOpenLibraryDefaultUserAgentAndInterval() {
        XCTAssertEqual(RateLimiter.openLibraryUserAgent, "Cairn/1.0 (personal macOS app)")
        XCTAssertEqual(RateLimiter.musicBrainzUserAgent, "Cairn/1.0 (https://github.com/tejas-kale/cairn)")
        XCTAssertEqual(RateLimiter.defaultOpenLibraryInterval, .milliseconds(350))
        XCTAssertEqual(RateLimiter.defaultMusicBrainzInterval, .milliseconds(1100))
        XCTAssertEqual(RateLimiter.defaultITunesInterval, .milliseconds(3100))
    }

    func testEnforcesMinimum350msSpacingPerHostWithInjectableClock() async throws {
        let clock = FakeClock()
        let limiter = RateLimiter(
            minimumIntervalsByHost: ["openlibrary.org": .milliseconds(350)],
            now: { clock.current },
            sleep: { duration in await clock.recordSleep(duration) }
        )

        try await limiter.waitIfNeeded(for: "openlibrary.org")
        try await limiter.waitIfNeeded(for: "openlibrary.org")
        try await limiter.waitIfNeeded(for: "openlibrary.org")

        let sleeps = clock.recordedSleeps
        XCTAssertEqual(sleeps, [.milliseconds(350), .milliseconds(350)])
    }

    func testDifferentHostsDoNotThrottleEachOther() async throws {
        let clock = FakeClock()
        let limiter = RateLimiter(
            minimumIntervalsByHost: [
                "openlibrary.org": .milliseconds(350),
                "api.themoviedb.org": .milliseconds(100),
            ],
            now: { clock.current },
            sleep: { duration in await clock.recordSleep(duration) }
        )

        try await limiter.waitIfNeeded(for: "openlibrary.org")
        try await limiter.waitIfNeeded(for: "api.themoviedb.org")

        let sleeps = clock.recordedSleeps
        XCTAssertTrue(sleeps.isEmpty)
    }

    func testRealSleepSpacingForShortInterval() async throws {
        let limiter = RateLimiter(
            minimumIntervalsByHost: ["example.org": .milliseconds(60)]
        )
        let start = ContinuousClock.now
        try await limiter.waitIfNeeded(for: "example.org")
        try await limiter.waitIfNeeded(for: "example.org")
        let elapsed = start.duration(to: ContinuousClock.now)

        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(50))
    }
}

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now
    private var sleeps: [Duration] = []

    var current: ContinuousClock.Instant {
        lock.withLock { instant }
    }

    var recordedSleeps: [Duration] {
        lock.withLock { sleeps }
    }

    func recordSleep(_ duration: Duration) async {
        lock.withLock {
            sleeps.append(duration)
            instant = instant.advanced(by: duration)
        }
    }
}
