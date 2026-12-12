import XCTest
@testable import CairnModel

final class OpenAtLoginPreferenceTests: XCTestCase {
    private var preferences: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "OpenAtLoginPreferenceTests.\(UUID().uuidString)"
        preferences = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        preferences.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testOnByDefault() {
        XCTAssertTrue(OpenAtLoginPreference.load(from: preferences))
    }

    func testStartsFromTheOldCombinedSwitch() {
        preferences.set(false, forKey: OpenAtLoginPreference.legacyShowTodayKey)

        XCTAssertFalse(OpenAtLoginPreference.load(from: preferences))
    }

    func testChangingOnlyTodayAfterLoadingLeavesOpenAtLoginAlone() {
        preferences.set(false, forKey: OpenAtLoginPreference.legacyShowTodayKey)
        _ = OpenAtLoginPreference.load(from: preferences)

        preferences.set(true, forKey: OpenAtLoginPreference.legacyShowTodayKey)

        XCTAssertFalse(OpenAtLoginPreference.load(from: preferences))
    }

    func testASavedValueWins() {
        preferences.set(true, forKey: OpenAtLoginPreference.legacyShowTodayKey)
        OpenAtLoginPreference.save(false, to: preferences)

        XCTAssertFalse(OpenAtLoginPreference.load(from: preferences))
    }
}
