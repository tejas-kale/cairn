import Foundation
import CairnModel
import CairnQueue

/// How many sessions a deadline needs and how many are already booked (spec-v2 §4).
public struct SessionsNeeded: Equatable, Sendable {
    /// ⌈remaining ÷ amount per session⌉.
    public var needed: Int
    /// Sessions booked from now until the date.
    public var booked: Int

    public init(needed: Int, booked: Int) {
        self.needed = needed
        self.booked = booked
    }

    /// The shortfall Push and Add books.
    public var more: Int { max(0, needed - booked) }

    /// "At 45 pages a session that's 11 sessions. 2 are booked; booked sessions stay where they are."
    public func sentence(amount: Int, unit: String) -> String {
        let sessions = needed == 1 ? "1 session" : "\(needed) sessions"
        let bookedText = booked == 1 ? "1 is booked" : "\(booked) are booked"
        return "At \(amount) \(unit) a session that's \(sessions). \(bookedText); booked sessions stay where they are."
    }
}

/// The amount one session gets through, and the sessions an item still needs (spec-v2 §4, §9).
public enum SessionNeeds {
    /// Pages, episodes or lessons per session for `item`. Films and albums are one session each,
    /// and podcasts follow series.
    /// "pages", "episodes", "lesson" for the sessions-needed sentence.
    public static func unitName(for item: Item, amount: Int) -> String {
        switch item.type {
        case .book: amount == 1 ? "page" : "pages"
        case .series, .podcast: amount == 1 ? "episode" : "episodes"
        case .course: amount == 1 ? "lesson" : "lessons"
        case .film: "film"
        case .album: "album"
        }
    }

    public static func amountPerSession(for item: Item, settings: SessionSettings) -> Int {
        switch item.type {
        case .book: max(1, settings.pagesPerSession)
        case .series, .podcast: max(1, settings.episodesPerSession)
        case .course: max(1, settings.lessonsPerSession)
        case .film, .album: 1
        }
    }

    /// ⌈remaining ÷ amount per session⌉, or nil when Cairn does not know the item's length.
    public static func sessionsToFinish(_ item: Item, settings: SessionSettings) -> Int? {
        switch item.type {
        case .film, .album:
            return 1
        case .book, .series, .podcast, .course:
            guard let length = item.length, length.value > 0 else { return nil }
            let remaining = DeadlineEngine.remainingLength(for: item)
            let amount = Double(amountPerSession(for: item, settings: settings))
            return Int((remaining / amount).rounded(.up))
        }
    }
}

extension SessionPlanner {
    /// How far back a session can still count as missed.
    public static let missedLookbackDays = 7

    /// Sessions that ended with no progress logged on the item since they started (spec-v2 §4).
    /// Only an open item's sessions from the last week count.
    public static func missedSessions(
        _ sessions: [Session],
        item: Item,
        now: Date,
        calendar: Calendar = .current
    ) -> [Session] {
        guard item.status == .inProgress || item.status == .paused else { return [] }
        let earliest = calendar.date(byAdding: .day, value: -missedLookbackDays, to: now) ?? now
        let logged = item.lastProgressLogged
        return sessions
            .filter { session in
                session.itemID == item.id
                    && session.end <= now
                    && session.start >= earliest
                    && (logged.map { $0 < session.start } ?? true)
            }
            .sorted { $0.start < $1.start }
    }

    /// All of Cairn's sessions overlapping the range, on any item, soonest first.
    public func allSessions(from start: Date, to end: Date) async throws -> [Session] {
        try await client.listEvents(from: start, to: end)
            .compactMap { Session(event: $0) }
            .filter { $0.start < end && $0.end > start }
            .sorted { $0.start < $1.start }
    }

    /// The item's missed sessions, read from the calendar.
    public func missedSessions(for item: Item) async throws -> [Session] {
        let start = calendar.date(byAdding: .day, value: -Self.missedLookbackDays, to: now) ?? now
        let found = try await sessions(for: item.id, from: start, to: now)
        return Self.missedSessions(found, item: item, now: now, calendar: calendar)
    }

    /// Sessions for the item that have not ended and start on or before `date`.
    public func sessionsBooked(for itemID: UUID, before date: CalendarDate) async throws -> Int {
        let next = date.addingDays(1, calendar: calendar)
        guard let end = calendar.date(from: DateComponents(year: next.year, month: next.month, day: next.day)),
              end > now else {
            return 0
        }
        let found = try await sessions(for: itemID, from: now, to: end)
        return found.filter { $0.end > now && $0.start < end }.count
    }

    /// The sessions `item` needs to finish by `date`, and how many are already booked by then.
    public func sessionsNeeded(
        for item: Item,
        settings: SessionSettings,
        before date: CalendarDate
    ) async throws -> SessionsNeeded? {
        guard let needed = SessionNeeds.sessionsToFinish(item, settings: settings) else { return nil }
        let booked = try await sessionsBooked(for: item.id, before: date)
        return SessionsNeeded(needed: needed, booked: booked)
    }

    /// Books `count` sessions at successive next free evenings, each at the usual time.
    @discardableResult
    public func addSessions(
        count: Int,
        for item: Item,
        length: TimeInterval,
        calendarID: String
    ) async throws -> [Session] {
        var added: [Session] = []
        for _ in 0..<max(0, count) {
            let start = try await nextFreeEvening(length: length)
            let session = try await addSession(
                itemID: item.id,
                type: item.type,
                itemTitle: item.title,
                start: start,
                length: length,
                calendarID: calendarID
            )
            added.append(session)
        }
        return added
    }
}
