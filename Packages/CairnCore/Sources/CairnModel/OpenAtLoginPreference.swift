import Foundation

/// The Mac's "Open at login" device preference (spec-v2 §8).
/// Before the Settings redesign one switch, stored under `showTodayInMenuBar`, meant both
/// "Open at login" and "Show Today in the menu bar".
public enum OpenAtLoginPreference {
    public static let key = "openAtLogin"
    public static let legacyShowTodayKey = "showTodayInMenuBar"

    /// The stored setting, on by default. The first load copies the old combined switch and saves it,
    /// so changing only "Show Today in the menu bar" afterwards leaves this setting alone.
    public static func load(from preferences: UserDefaults) -> Bool {
        if let value = preferences.object(forKey: key) as? Bool { return value }
        let migrated = preferences.object(forKey: legacyShowTodayKey) as? Bool ?? true
        save(migrated, to: preferences)
        return migrated
    }

    public static func save(_ value: Bool, to preferences: UserDefaults) {
        preferences.set(value, forKey: key)
    }
}
