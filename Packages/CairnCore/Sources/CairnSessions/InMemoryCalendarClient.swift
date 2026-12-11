import Foundation

/// In-memory calendar used by session planner tests. It grants full access when asked and
/// keeps events only in this process.
public final class InMemoryCalendarClient: CalendarClient, @unchecked Sendable {
    private struct State {
        var access: CalendarAccess
        var calendars: [CalendarRecord]
        var events: [String: CalendarEvent]
        var nextID: Int
        var handlers: [UUID: @Sendable () -> Void]
    }

    private let lock = NSLock()
    private var state: State

    public init(
        access: CalendarAccess = .full,
        calendars: [CalendarRecord] = [],
        events: [CalendarEvent] = []
    ) {
        var stored: [String: CalendarEvent] = [:]
        for event in events {
            stored[event.id] = event
        }
        state = State(
            access: access,
            calendars: calendars,
            events: stored,
            nextID: 1,
            handlers: [:]
        )
    }

    public func authorizationStatus() async -> CalendarAccess {
        withState { $0.access }
    }

    public func requestFullAccess() async throws -> Bool {
        try withState { state in
            switch state.access {
            case .full:
                return true
            case .denied:
                return false
            case .notDetermined:
                state.access = .full
                return true
            }
        }
    }

    public func listCalendars() async throws -> [CalendarRecord] {
        try withState { state in
            guard state.access == .full else { throw CalendarClientError.accessDenied }
            return state.calendars
        }
    }

    public func listEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        try withState { state in
            guard state.access == .full else { throw CalendarClientError.accessDenied }
            return state.events.values
                .filter { $0.start < end && $0.end > start }
                .sorted { lhs, rhs in
                    if lhs.start != rhs.start { return lhs.start < rhs.start }
                    return lhs.id < rhs.id
                }
        }
    }

    public func addEvent(_ draft: CalendarEventDraft) async throws -> CalendarEvent {
        guard draft.end > draft.start else { throw CalendarClientError.invalidEvent }
        let event: CalendarEvent = try mutate { state in
            guard state.access == .full else { throw CalendarClientError.accessDenied }
            guard state.calendars.contains(where: { $0.id == draft.calendarID }) else {
                throw CalendarClientError.calendarNotFound
            }
            let id = "event-\(state.nextID)"
            state.nextID += 1
            let event = CalendarEvent(
                id: id,
                calendarID: draft.calendarID,
                title: draft.title,
                start: draft.start,
                end: draft.end,
                url: draft.url
            )
            state.events[id] = event
            return event
        }
        return event
    }

    public func moveEvent(id: String, start: Date, end: Date) async throws -> CalendarEvent {
        guard end > start else { throw CalendarClientError.invalidEvent }
        return try mutate { state in
            guard state.access == .full else { throw CalendarClientError.accessDenied }
            guard var event = state.events[id] else { throw CalendarClientError.eventNotFound }
            event.start = start
            event.end = end
            state.events[id] = event
            return event
        }
    }

    public func deleteEvent(id: String) async throws {
        try mutate { state in
            guard state.access == .full else { throw CalendarClientError.accessDenied }
            guard state.events.removeValue(forKey: id) != nil else {
                throw CalendarClientError.eventNotFound
            }
        }
    }

    public func observeChanges(_ handler: @escaping @Sendable () -> Void) -> CalendarObservation {
        let id = UUID()
        lock.lock()
        state.handlers[id] = handler
        lock.unlock()
        return CalendarObservation { [weak self] in
            self?.removeHandler(id)
        }
    }

    /// Synchronous so `NSLock` stays out of the async methods. The SDK marks
    /// `lock()` unavailable from an asynchronous context.
    private func withState<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    private func removeHandler(_ id: UUID) {
        lock.lock()
        state.handlers.removeValue(forKey: id)
        lock.unlock()
    }

    private func mutate<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        let result: T
        let handlers: [@Sendable () -> Void]
        do {
            result = try body(&state)
            handlers = Array(state.handlers.values)
        } catch {
            lock.unlock()
            throw error
        }
        lock.unlock()
        handlers.forEach { $0() }
        return result
    }
}
