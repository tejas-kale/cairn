import Foundation
import CairnModel

/// A clock time on the planner's calendar, such as 21:00.
public struct ClockTime: Hashable, Sendable {
    public var hour: Int
    public var minute: Int

    public init?(hour: Int, minute: Int) {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.hour = hour
        self.minute = minute
    }

    /// Used when the owner has not booked a session yet (spec v2 §4).
    public static let fallback = ClockTime(hour: 21, minute: 0)!

    public var display: String {
        String(format: "%02d:%02d", hour, minute)
    }

    /// Parses `HH:mm`. Anything else is the 21:00 fallback.
    public static func parse(_ text: String) -> ClockTime {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              let time = ClockTime(hour: hour, minute: minute) else {
            return .fallback
        }
        return time
    }
}

/// The start time Cairn offers for a new session.
public struct UsualTime: Hashable, Sendable {
    public var time: ClockTime
    /// False when `time` is the fallback because there is no session history.
    public var isLearned: Bool

    public init(time: ClockTime, isLearned: Bool) {
        self.time = time
        self.isLearned = isLearned
    }
}

/// `cairn://item/<id>` carried on the calendar event. Cairn finds its sessions by this link.
public enum SessionLink {
    public static func url(for itemID: UUID) -> URL {
        URL(string: "cairn://item/\(itemID.uuidString)")!
    }

    public static func itemID(from url: URL?) -> UUID? {
        guard let url, url.scheme?.lowercased() == "cairn", url.host?.lowercased() == "item" else {
            return nil
        }
        let raw = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !raw.contains("/") else { return nil }
        return UUID(uuidString: raw)
    }
}

/// "Read / Watch / Listen / Study: <title>" (spec v2 §4).
public enum SessionTitle {
    public static func verb(for type: ItemType) -> String {
        switch type {
        case .book: "Read"
        case .film, .series: "Watch"
        case .album, .podcast: "Listen"
        case .course: "Study"
        }
    }

    public static func make(type: ItemType, title: String) -> String {
        "\(verb(for: type)): \(title)"
    }
}

/// One session: a calendar event linked back to an item. The calendar is the only record.
public struct Session: Identifiable, Hashable, Sendable {
    public var id: String
    public var itemID: UUID
    public var title: String
    public var start: Date
    public var end: Date
    public var calendarID: String
    /// EventKit's `calendarItemIdentifier`, used by Open in Calendar. Nil when the
    /// event was not read from EventKit.
    public var calendarItemID: String?

    public var length: TimeInterval { end.timeIntervalSince(start) }

    public var lengthMinutes: Int {
        max(1, Int((length / 60).rounded()))
    }

    public init(
        id: String,
        itemID: UUID,
        title: String,
        start: Date,
        end: Date,
        calendarID: String,
        calendarItemID: String? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.start = start
        self.end = end
        self.calendarID = calendarID
        self.calendarItemID = calendarItemID
    }

    public init?(event: CalendarEvent) {
        guard let itemID = SessionLink.itemID(from: event.url) else { return nil }
        self.init(
            id: event.id,
            itemID: itemID,
            title: event.title,
            start: event.start,
            end: event.end,
            calendarID: event.calendarID,
            calendarItemID: event.calendarItemID
        )
    }
}

/// Finds sessions, the usual time, the next free evening, and the event a proposed time clashes with.
public struct SessionPlanner: Sendable {
    /// How many of the latest sessions teach the usual time.
    public static let recentSessionLimit = 30
    /// Sessions older than this are not recent.
    public static let recentHistoryDays = 365
    /// How far ahead a free-evening search reads the calendar. Sessions that have not
    /// started yet do not teach the usual time.
    public static let recentFutureDays = 90
    /// How many days ahead "next free evening" looks, starting tomorrow.
    public static let freeEveningHorizonDays = 60

    public var client: any CalendarClient
    public var calendar: Calendar
    public var now: Date
    public var usualTimeFallback: ClockTime

    public init(
        client: any CalendarClient,
        calendar: Calendar = .current,
        now: Date = Date(),
        usualTimeFallback: ClockTime = .fallback
    ) {
        self.client = client
        self.calendar = calendar
        self.now = now
        self.usualTimeFallback = usualTimeFallback
    }

    /// Cairn's sessions for one item that overlap the range. Other events are ignored.
    public func sessions(for itemID: UUID, from start: Date, to end: Date) async throws -> [Session] {
        let events = try await client.listEvents(from: start, to: end)
        return Self.sessions(in: events)
            .filter { $0.itemID == itemID && $0.start < end && $0.end > start }
            .sorted { $0.start < $1.start }
    }

    /// Sessions for one item that have not ended, soonest first.
    public func upcomingSessions(for itemID: UUID) async throws -> [Session] {
        let start = now.addingTimeInterval(-36 * 60 * 60)
        let end = calendar.date(byAdding: .day, value: 366, to: now) ?? now.addingTimeInterval(366 * 24 * 60 * 60)
        return try await sessions(for: itemID, from: start, to: end).filter { $0.end >= now }
    }

    /// The most common start time over the latest sessions that have already started,
    /// or the fallback when there is no history.
    public func usualTime() async throws -> UsualTime {
        let events = try await planningEvents()
        return Self.usualTime(in: events, now: now, calendar: calendar, fallback: usualTimeFallback)
    }

    /// The first day from tomorrow where the usual time and `length` are free.
    /// `ignoring` is a session being moved, so it does not block its own slot.
    public func nextFreeEvening(length: TimeInterval, ignoring eventID: String? = nil) async throws -> Date {
        let events = try await planningEvents()
        let usual = Self.usualTime(in: events, now: now, calendar: calendar, fallback: usualTimeFallback).time
        for day in 1...Self.freeEveningHorizonDays {
            guard let start = date(daysAfterToday: day, time: usual) else { continue }
            if Self.clashingTitle(at: start, length: length, in: events, ignoring: eventID) == nil {
                return start
            }
        }
        return date(daysAfterToday: 1, time: usual) ?? now
    }

    /// The title of the event a proposed interval overlaps, or nil when the time is free.
    public func clashingEventTitle(
        at start: Date,
        length: TimeInterval,
        ignoring eventID: String? = nil
    ) async throws -> String? {
        let end = start.addingTimeInterval(max(length, 0))
        let events = try await client.listEvents(
            from: start.addingTimeInterval(-24 * 60 * 60),
            to: end.addingTimeInterval(24 * 60 * 60)
        )
        return Self.clashingTitle(at: start, length: length, in: events, ignoring: eventID)
    }

    /// Tomorrow at the same clock time as `sessionStart`.
    public func tomorrowSameTime(as sessionStart: Date) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: sessionStart)
        let time = ClockTime(hour: parts.hour ?? usualTimeFallback.hour, minute: parts.minute ?? 0) ?? usualTimeFallback
        return date(daysAfterToday: 1, time: time) ?? now
    }

    public func addSession(
        itemID: UUID,
        type: ItemType,
        itemTitle: String,
        start: Date,
        length: TimeInterval,
        calendarID: String
    ) async throws -> Session {
        guard length > 0 else { throw CalendarClientError.invalidEvent }
        let event = try await client.addEvent(
            CalendarEventDraft(
                calendarID: calendarID,
                title: SessionTitle.make(type: type, title: itemTitle),
                start: start,
                end: start.addingTimeInterval(length),
                url: SessionLink.url(for: itemID)
            )
        )
        guard let session = Session(event: event) else {
            throw CalendarClientError.invalidEvent
        }
        return session
    }

    public func moveSession(id: String, to start: Date, length: TimeInterval) async throws -> Session {
        guard length > 0 else { throw CalendarClientError.invalidEvent }
        let event = try await client.moveEvent(id: id, start: start, end: start.addingTimeInterval(length))
        guard let session = Session(event: event) else {
            throw CalendarClientError.invalidEvent
        }
        return session
    }

    public func deleteSession(id: String) async throws {
        try await client.deleteEvent(id: id)
    }

    private func planningEvents() async throws -> [CalendarEvent] {
        let start = calendar.date(byAdding: .day, value: -Self.recentHistoryDays, to: now) ?? now
        let end = calendar.date(byAdding: .day, value: Self.recentFutureDays, to: now) ?? now
        return try await client.listEvents(from: start, to: end)
    }

    private func date(daysAfterToday days: Int, time: ClockTime) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) else {
            return nil
        }
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = time.hour
        parts.minute = time.minute
        parts.second = 0
        return calendar.date(from: parts)
    }

    private static func sessions(in events: [CalendarEvent]) -> [Session] {
        events.compactMap { Session(event: $0) }
    }

    private static func usualTime(
        in events: [CalendarEvent],
        now: Date,
        calendar: Calendar,
        fallback: ClockTime
    ) -> UsualTime {
        guard let windowStart = calendar.date(byAdding: .day, value: -recentHistoryDays, to: now) else {
            return UsualTime(time: fallback, isLearned: false)
        }
        // Only sessions that have already started. A booking later this week is not history yet.
        let recent = sessions(in: events)
            .filter { $0.start >= windowStart && $0.start <= now }
            .sorted { $0.start > $1.start }
            .prefix(recentSessionLimit)
        guard !recent.isEmpty else {
            return UsualTime(time: fallback, isLearned: false)
        }

        struct Bucket {
            var count = 0
            var latest = Date.distantPast
        }
        var buckets: [ClockTime: Bucket] = [:]
        for session in recent {
            let parts = calendar.dateComponents([.hour, .minute], from: session.start)
            guard let hour = parts.hour, let minute = parts.minute, let time = ClockTime(hour: hour, minute: minute) else {
                continue
            }
            var bucket = buckets[time] ?? Bucket()
            bucket.count += 1
            if session.start > bucket.latest {
                bucket.latest = session.start
            }
            buckets[time] = bucket
        }
        guard let best = buckets.max(by: { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
            if lhs.value.latest != rhs.value.latest { return lhs.value.latest < rhs.value.latest }
            if lhs.key.hour != rhs.key.hour { return lhs.key.hour > rhs.key.hour }
            return lhs.key.minute > rhs.key.minute
        }) else {
            return UsualTime(time: fallback, isLearned: false)
        }
        return UsualTime(time: best.key, isLearned: true)
    }

    /// The overlapping event that starts first. A tie in start time uses the title.
    private static func clashingTitle(
        at start: Date,
        length: TimeInterval,
        in events: [CalendarEvent],
        ignoring eventID: String?
    ) -> String? {
        guard length > 0 else { return nil }
        let end = start.addingTimeInterval(length)
        let hits = events.filter { event in
            event.id != eventID && event.start < end && event.end > start
        }
        guard let hit = hits.min(by: { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.title < rhs.title
        }) else {
            return nil
        }
        let title = hit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Busy" : title
    }
}
