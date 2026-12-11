import XCTest
@testable import CairnModel

/// What behind alerts need from the library: when progress was last logged, and the on/off setting.
final class BehindAlertModelTests: XCTestCase {
    private let loggedAt = Date(timeIntervalSince1970: 1_797_000_000) // 2026-12-11 (UTC)

    func testLoggingProgressRecordsWhenAndTheTimeRoundTripsThroughTheItemFile() throws {
        let today = CalendarDate(year: 2026, month: 12, day: 1)
        var book = Item(
            id: UUID(uuidString: "7F3C1234-5678-49AB-CDEF-0123456789AB")!,
            type: .book,
            title: "The Brothers Karamazov",
            length: ItemLength(value: 796, unit: .pages),
            added: today
        )
        try book.startAttempt(on: today)
        XCTAssertNil(book.lastProgressLogged)

        try book.logProgress(.page(312), at: loggedAt)
        XCTAssertEqual(book.lastProgressLogged, loggedAt)

        let encoded = FrontmatterCodec.encode(ItemDocument(item: book, body: ""))
        XCTAssertTrue(encoded.contains("progress_logged: \"2026-12-11T"), encoded)
        let decoded = try FrontmatterCodec.decode(encoded)
        XCTAssertEqual(decoded.item.lastProgressLogged, loggedAt)
        XCTAssertEqual(decoded.item, book)
    }

    func testAnItemFileWithoutAProgressLogTimeStillDecodes() throws {
        let raw = """
        ---
        id: 7f3c1234-5678-49ab-cdef-0123456789ab
        type: book
        title: Dune
        added: 2026-11-24
        attempts: [{start: 2026-11-25, start_precision: day, progress: {page: 40}, origin: cairn}]
        ---
        """
        let decoded = try FrontmatterCodec.decode(raw)
        XCTAssertEqual(decoded.item.attempts.first?.progress, .page(40))
        XCTAssertNil(decoded.item.lastProgressLogged)
    }

    func testBehindAlertsAreOnByDefaultAndTheSettingRoundTrips() throws {
        XCTAssertTrue(CairnConfig.default.behindAlerts)
        XCTAssertTrue(CairnConfigCodec.encode(.default).contains("behind_alerts: true"))

        var config = CairnConfig.default
        config.behindAlerts = false
        let yaml = CairnConfigCodec.encode(config)
        XCTAssertTrue(yaml.contains("behind_alerts: false"))
        XCTAssertEqual(try CairnConfigCodec.decode(yaml), config)

        XCTAssertTrue(try CairnConfigCodec.decode("first_run_completed: true\n").behindAlerts)
    }
}
