import Foundation

/// Pace defaults per item type (spec §7, §11).
public struct PaceSettings: Hashable, Codable, Sendable {
    public var pagesPerDay: Int
    public var episodesPerDay: Int
    public var lessonsPerTwoDays: Int

    public init(pagesPerDay: Int = 30, episodesPerDay: Int = 1, lessonsPerTwoDays: Int = 1) {
        self.pagesPerDay = pagesPerDay
        self.episodesPerDay = episodesPerDay
        self.lessonsPerTwoDays = lessonsPerTwoDays
    }

    public static let `default` = PaceSettings()
}

/// Deadline reminder settings stored in `Cairn.yaml` (spec §7, §11).
public struct DeadlineReminderSettings: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var time: String

    public init(enabled: Bool = true, time: String = "09:00") {
        self.enabled = enabled
        self.time = time
    }

    public static let `default` = DeadlineReminderSettings()
}

/// Site-to-kind lists stored in `Cairn.yaml` (spec §8, §11).
public struct SiteLists: Hashable, Codable, Sendable {
    public var video: [String]
    public var episode: [String]
    public var deepwellOnly: [String]

    public init(
        video: [String] = ["youtube.com", "youtu.be"],
        episode: [String] = ["liberopodcast.com", "pushkin.fm", "npr.org"],
        deepwellOnly: [String] = []
    ) {
        self.video = video
        self.episode = episode
        self.deepwellOnly = deepwellOnly
    }

    public static let `default` = SiteLists()
}

/// Session defaults stored in `Cairn.yaml` (spec v2 §8).
/// A booked session is a calendar event and is never written here.
public struct SessionSettings: Hashable, Codable, Sendable {
    public var defaultLengthMinutes: Int
    /// `HH:mm` used only when the owner has no recent sessions. The usual time itself is learned.
    public var usualTimeFallback: String

    public static let lengthChoices = [30, 60, 90, 120]

    /// The length menu, plus `minutes` when the owner has a length outside that list.
    public static func lengthOptions(including minutes: Int) -> [Int] {
        var options = lengthChoices
        if minutes > 0, !options.contains(minutes) {
            options.append(minutes)
            options.sort()
        }
        return options
    }

    /// How much one session gets through, per type (spec-v2 §4). An assumption the owner can change.
    public var pagesPerSession: Int
    public var episodesPerSession: Int
    public var lessonsPerSession: Int

    public init(
        defaultLengthMinutes: Int = 90,
        usualTimeFallback: String = "21:00",
        pagesPerSession: Int = 45,
        episodesPerSession: Int = 2,
        lessonsPerSession: Int = 1
    ) {
        self.defaultLengthMinutes = defaultLengthMinutes
        self.usualTimeFallback = usualTimeFallback
        self.pagesPerSession = pagesPerSession
        self.episodesPerSession = episodesPerSession
        self.lessonsPerSession = lessonsPerSession
    }

    public static let `default` = SessionSettings()
}

/// Library-wide settings stored in `Cairn.yaml` (spec §4, §11).
public struct CairnConfig: Hashable, Sendable {
    public var pace: PaceSettings
    public var deadlineReminders: DeadlineReminderSettings
    public var sessions: SessionSettings
    public var siteLists: SiteLists
    public var ignoredIDs: [String: [String]]
    public var importPreferences: [String: String]
    public var firstRunCompleted: Bool
    /// Whether behind alerts are on (spec-v2 §8). Which device sends them is a device preference, not stored here.
    public var behindAlerts: Bool
    public var extraSettings: [String]

    public init(
        pace: PaceSettings = .default,
        deadlineReminders: DeadlineReminderSettings = .default,
        sessions: SessionSettings = .default,
        siteLists: SiteLists = .default,
        ignoredIDs: [String: [String]] = [:],
        importPreferences: [String: String] = [:],
        firstRunCompleted: Bool = false,
        behindAlerts: Bool = true,
        extraSettings: [String] = []
    ) {
        self.pace = pace
        self.deadlineReminders = deadlineReminders
        self.sessions = sessions
        self.siteLists = siteLists
        self.ignoredIDs = ignoredIDs
        self.importPreferences = importPreferences
        self.firstRunCompleted = firstRunCompleted
        self.behindAlerts = behindAlerts
        self.extraSettings = extraSettings
    }

    public static let `default` = CairnConfig()

    /// Total count of ignored external IDs across all providers.
    public var ignoredIDCount: Int {
        ignoredIDs.values.reduce(0) { $0 + $1.count }
    }

    /// Adds non-empty `(provider, id)` pairs without duplicating existing values, returning only newly added entries.
    @discardableResult
    public mutating func addIgnoredIDs(_ ids: [String: String]) -> [String: [String]] {
        var added: [String: [String]] = [:]
        for key in ids.keys.sorted() {
            guard !key.isEmpty, let value = ids[key], !value.isEmpty else { continue }
            var list = ignoredIDs[key] ?? []
            if !list.contains(value) {
                list.append(value)
                ignoredIDs[key] = list
                added[key, default: []].append(value)
            }
        }
        return added
    }

    /// Removes only the specified `(provider, ids)` entries, pruning any provider keys that become empty.
    public mutating func removeIgnoredIDs(_ ids: [String: [String]]) {
        for (key, valuesToRemove) in ids {
            let removeSet = Set(valuesToRemove)
            guard var list = ignoredIDs[key] else { continue }
            list.removeAll { removeSet.contains($0) }
            if list.isEmpty {
                ignoredIDs.removeValue(forKey: key)
            } else {
                ignoredIDs[key] = list
            }
        }
    }
}

/// Encodes and decodes `Cairn.yaml` while preserving unknown top-level settings.
public enum CairnConfigCodec {
    private static let knownKeys: Set<String> = [
        "pace", "deadline_reminders", "sessions", "site_lists", "ignored_ids", "import_preferences", "first_run_completed",
        "behind_alerts",
    ]

    public static func encode(_ config: CairnConfig) -> String {
        var lines: [String] = []
        lines.append("pace:")
        lines.append("  pages_per_day: \(config.pace.pagesPerDay)")
        lines.append("  episodes_per_day: \(config.pace.episodesPerDay)")
        lines.append("  lessons_per_two_days: \(config.pace.lessonsPerTwoDays)")

        lines.append("deadline_reminders:")
        lines.append("  enabled: \(config.deadlineReminders.enabled ? "true" : "false")")
        lines.append("  time: \(YAMLSubset.quote(config.deadlineReminders.time))")

        lines.append("sessions:")
        lines.append("  default_length_minutes: \(config.sessions.defaultLengthMinutes)")
        lines.append("  usual_time_fallback: \(YAMLSubset.quote(config.sessions.usualTimeFallback))")
        lines.append("  pages_per_session: \(config.sessions.pagesPerSession)")
        lines.append("  episodes_per_session: \(config.sessions.episodesPerSession)")
        lines.append("  lessons_per_session: \(config.sessions.lessonsPerSession)")

        lines.append("site_lists:")
        lines.append("  video: \(formatStringList(config.siteLists.video))")
        lines.append("  episode: \(formatStringList(config.siteLists.episode))")
        lines.append("  deepwell_only: \(formatStringList(config.siteLists.deepwellOnly))")

        if config.ignoredIDs.isEmpty {
            lines.append("ignored_ids: {}")
        } else {
            lines.append("ignored_ids:")
            for key in config.ignoredIDs.keys.sorted() {
                let values = config.ignoredIDs[key] ?? []
                lines.append("  \(YAMLSubset.formatScalar(key)): \(formatStringList(values))")
            }
        }

        if config.importPreferences.isEmpty {
            lines.append("import_preferences: {}")
        } else {
            lines.append("import_preferences:")
            for key in config.importPreferences.keys.sorted() {
                let value = config.importPreferences[key] ?? ""
                lines.append("  \(YAMLSubset.formatScalar(key)): \(YAMLSubset.formatScalar(value))")
            }
        }

        lines.append("first_run_completed: \(config.firstRunCompleted ? "true" : "false")")
        lines.append("behind_alerts: \(config.behindAlerts ? "true" : "false")")
        lines.append(contentsOf: config.extraSettings)
        return lines.joined(separator: "\n") + "\n"
    }

    public static func decode(_ text: String) throws -> CairnConfig {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")
        let entries = YAMLSubset.splitTopLevelEntries(rawLines)

        var parsed: [String: YAMLSubset.Node] = [:]
        var extras: [String] = []
        for entry in entries {
            if knownKeys.contains(entry.key) {
                parsed[entry.key] = try YAMLSubset.parseEntry(entry)
            } else {
                extras.append(contentsOf: entry.rawLines)
            }
        }

        var config = CairnConfig.default
        config.extraSettings = extras

        if let paceNode = parsed["pace"], paceNode != .null {
            if let v = paceNode["pages_per_day"]?.stringValue, let n = Int(v) { config.pace.pagesPerDay = n }
            if let v = paceNode["episodes_per_day"]?.stringValue, let n = Int(v) { config.pace.episodesPerDay = n }
            if let v = paceNode["lessons_per_two_days"]?.stringValue, let n = Int(v) { config.pace.lessonsPerTwoDays = n }
        }

        if let remNode = parsed["deadline_reminders"], remNode != .null {
            if let v = remNode["enabled"]?.stringValue?.lowercased() {
                config.deadlineReminders.enabled = (v == "true" || v == "yes")
            }
            if let t = remNode["time"]?.stringValue, !t.isEmpty {
                config.deadlineReminders.time = t
            }
        }

        if let sessionsNode = parsed["sessions"], sessionsNode != .null {
            if let v = sessionsNode["default_length_minutes"]?.stringValue, let n = Int(v), n > 0 {
                config.sessions.defaultLengthMinutes = n
            }
            if let v = sessionsNode["pages_per_session"]?.stringValue, let n = Int(v), n > 0 {
                config.sessions.pagesPerSession = n
            }
            if let v = sessionsNode["episodes_per_session"]?.stringValue, let n = Int(v), n > 0 {
                config.sessions.episodesPerSession = n
            }
            if let v = sessionsNode["lessons_per_session"]?.stringValue, let n = Int(v), n > 0 {
                config.sessions.lessonsPerSession = n
            }
            if let t = sessionsNode["usual_time_fallback"]?.stringValue, !t.isEmpty {
                config.sessions.usualTimeFallback = t
            }
        }

        if let sitesNode = parsed["site_lists"], sitesNode != .null {
            if let list = decodeStringList(sitesNode["video"]) { config.siteLists.video = list }
            if let list = decodeStringList(sitesNode["episode"]) { config.siteLists.episode = list }
            if let list = decodeStringList(sitesNode["deepwell_only"]) { config.siteLists.deepwellOnly = list }
        }

        if let ignoredNode = parsed["ignored_ids"], let map = ignoredNode.mapEntries {
            var dict: [String: [String]] = [:]
            for (k, v) in map {
                dict[k] = decodeStringList(v) ?? []
            }
            config.ignoredIDs = dict
        }

        if let prefsNode = parsed["import_preferences"], let map = prefsNode.mapEntries {
            var dict: [String: String] = [:]
            for (k, v) in map {
                if let s = v.stringValue { dict[k] = s }
            }
            config.importPreferences = dict
        }

        if let firstRun = parsed["first_run_completed"]?.stringValue?.lowercased() {
            config.firstRunCompleted = (firstRun == "true" || firstRun == "yes")
        }

        if let behind = parsed["behind_alerts"]?.stringValue?.lowercased() {
            config.behindAlerts = (behind == "true" || behind == "yes")
        }

        return config
    }

    private static func formatStringList(_ items: [String]) -> String {
        "[\(items.map { YAMLSubset.formatScalar($0) }.joined(separator: ", "))]"
    }

    private static func decodeStringList(_ node: YAMLSubset.Node?) -> [String]? {
        guard let list = node?.listItems else { return nil }
        return list.compactMap(\.stringValue)
    }
}
