import XCTest
@testable import CairnModel

final class ConfigAndQueueCodecTests: XCTestCase {
    func testDefaultConfigRoundTrip() throws {
        let config = CairnConfig.default
        let yaml = CairnConfigCodec.encode(config)

        XCTAssertTrue(yaml.contains("pages_per_day: 30"))
        XCTAssertTrue(yaml.contains("episodes_per_day: 1"))
        XCTAssertTrue(yaml.contains("lessons_per_two_days: 1"))
        XCTAssertTrue(yaml.contains("enabled: true"))
        XCTAssertTrue(yaml.contains("time: \"09:00\""))
        XCTAssertTrue(yaml.contains("default_length_minutes: 90"))
        XCTAssertTrue(yaml.contains("usual_time_fallback: \"21:00\""))
        XCTAssertTrue(yaml.contains("first_run_completed: false"))

        let decoded = try CairnConfigCodec.decode(yaml)
        XCTAssertEqual(decoded, config)
    }

    func testConfigPreservesUnknownKeysAndCustomValues() throws {
        let raw = """
        pace:
          pages_per_day: 40
          episodes_per_day: 2
          lessons_per_two_days: 3
        deadline_reminders:
          enabled: false
          time: "08:30"
        site_lists:
          video: [youtube.com, vimeo.com]
          episode:
            - liberopodcast.com
            - pushkin.fm
          deepwell_only: [medium.com]
        ignored_ids:
          imdb: [tt0000001, tt0000002]
        import_preferences:
          goodreads_default_format: paper
        first_run_completed: true
        custom_extension_setting:
          nested: value
        """

        var decoded = try CairnConfigCodec.decode(raw)
        XCTAssertEqual(decoded.pace.pagesPerDay, 40)
        XCTAssertEqual(decoded.pace.episodesPerDay, 2)
        XCTAssertEqual(decoded.pace.lessonsPerTwoDays, 3)
        XCTAssertEqual(decoded.deadlineReminders.enabled, false)
        XCTAssertEqual(decoded.deadlineReminders.time, "08:30")
        XCTAssertEqual(decoded.siteLists.video, ["youtube.com", "vimeo.com"])
        XCTAssertEqual(decoded.siteLists.episode, ["liberopodcast.com", "pushkin.fm"])
        XCTAssertEqual(decoded.siteLists.deepwellOnly, ["medium.com"])
        XCTAssertEqual(decoded.ignoredIDs["imdb"], ["tt0000001", "tt0000002"])
        XCTAssertEqual(decoded.importPreferences["goodreads_default_format"], "paper")
        XCTAssertEqual(decoded.firstRunCompleted, true)

        decoded.pace.pagesPerDay = 50
        let reencoded = CairnConfigCodec.encode(decoded)
        XCTAssertTrue(reencoded.contains("custom_extension_setting:\n  nested: value"))

        let redecoded = try CairnConfigCodec.decode(reencoded)
        XCTAssertEqual(redecoded, decoded)
    }

    func testSessionSettingsRoundTripAndDefaultWhenMissing() throws {
        var config = CairnConfig.default
        XCTAssertEqual(config.sessions.defaultLengthMinutes, 90)
        XCTAssertEqual(config.sessions.usualTimeFallback, "21:00")

        config.sessions.defaultLengthMinutes = 60
        config.sessions.usualTimeFallback = "20:30"
        let decoded = try CairnConfigCodec.decode(CairnConfigCodec.encode(config))
        XCTAssertEqual(decoded.sessions.defaultLengthMinutes, 60)
        XCTAssertEqual(decoded.sessions.usualTimeFallback, "20:30")

        let missing = try CairnConfigCodec.decode("pace:\n  pages_per_day: 30\n")
        XCTAssertEqual(missing.sessions, .default)
    }

    func testQueueCodecEmptyAndOrderedUUIDs() throws {
        let emptyEncoded = QueueCodec.encode([])
        XCTAssertEqual(emptyEncoded, "[]\n")
        XCTAssertEqual(try QueueCodec.decode(emptyEncoded), [])
        XCTAssertEqual(try QueueCodec.decode(""), [])
        XCTAssertEqual(try QueueCodec.decode("# empty queue\n"), [])

        let id1 = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let id2 = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let encoded = QueueCodec.encode([id1, id2])
        XCTAssertEqual(
            encoded,
            """
            - 11111111-1111-4111-8111-111111111111
            - 22222222-2222-4222-8222-222222222222

            """
        )
        XCTAssertEqual(try QueueCodec.decode(encoded), [id1, id2])
    }

    func testQueueCodecDecodesFlowList() throws {
        let id1 = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let id2 = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let decoded = try QueueCodec.decode("[\(id1.uuidString.lowercased()), \(id2.uuidString.lowercased())]")
        XCTAssertEqual(decoded, [id1, id2])
    }
}
