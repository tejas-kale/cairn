import CoreGraphics
import EventKit
import Foundation

/// EventKit-backed calendar client. Asks for full access so Cairn can read other events
/// (to find a free evening and name a clash) and write a session.
///
/// Compiles on macOS and iOS. The Mac app is what presents the permission prompt.
///
/// `EKEventStore` has to stay on one thread. A lock only stops two calls overlapping;
/// each `await` can resume on a different thread from the cooperative pool. Every store
/// call runs on the main actor, which is also the thread that presents the access prompt
/// and the thread `SessionsModel` is already on.
public final class EventKitCalendarClient: CalendarClient, @unchecked Sendable {
    /// Carries the store onto the main actor. The store is messaged only inside
    /// `@MainActor` methods; this wrapper is how that reference is allowed to cross.
    private struct StoreRef: @unchecked Sendable {
        let store: EKEventStore
    }

    private let ref: StoreRef

    public init(store: EKEventStore = EKEventStore()) {
        self.ref = StoreRef(store: store)
    }

    public func authorizationStatus() async -> CalendarAccess {
        Self.access(from: EKEventStore.authorizationStatus(for: .event))
    }

    public func requestFullAccess() async throws -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined, .writeOnly:
            return try await Self.requestFullAccess(ref)
        @unknown default:
            return try await Self.requestFullAccess(ref)
        }
    }

    public func listCalendars() async throws -> [CalendarRecord] {
        try requireFullAccess()
        return try await Self.listCalendars(ref)
    }

    public func listEvents(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        try requireFullAccess()
        return try await Self.listEvents(ref, from: start, to: end)
    }

    public func addEvent(_ draft: CalendarEventDraft) async throws -> CalendarEvent {
        guard draft.end > draft.start else { throw CalendarClientError.invalidEvent }
        try requireFullAccess()
        return try await Self.addEvent(ref, draft)
    }

    public func moveEvent(id: String, start: Date, end: Date) async throws -> CalendarEvent {
        guard end > start else { throw CalendarClientError.invalidEvent }
        try requireFullAccess()
        return try await Self.moveEvent(ref, id: id, start: start, end: end)
    }

    public func deleteEvent(id: String) async throws {
        try requireFullAccess()
        try await Self.deleteEvent(ref, id: id)
    }

    public func observeChanges(_ handler: @escaping @Sendable () -> Void) -> CalendarObservation {
        // `SessionsModel` calls this on the main actor. The store is only used as the
        // notification's object, which has to be the same instance the other calls use.
        MainActor.assumeIsolated {
            let token = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: ref.store,
                queue: .main
            ) { _ in
                handler()
            }
            return CalendarObservation {
                NotificationCenter.default.removeObserver(token)
            }
        }
    }

    @MainActor
    private static func requestFullAccess(_ ref: StoreRef) async throws -> Bool {
        try await ref.store.requestFullAccessToEvents()
    }

    @MainActor
    private static func listCalendars(_ ref: StoreRef) throws -> [CalendarRecord] {
        let store = ref.store
        let defaultID = store.defaultCalendarForNewEvents?.calendarIdentifier
        return store.calendars(for: .event).map { calendar in
            let title: String? = calendar.title
            let cgColor: CGColor? = calendar.cgColor
            return CalendarRecord(
                id: calendar.calendarIdentifier,
                title: title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Calendar",
                color: CalendarColorReader.color(from: cgColor),
                allowsContentModifications: calendar.allowsContentModifications,
                isDefaultForNewEvents: calendar.calendarIdentifier == defaultID
            )
        }
    }

    @MainActor
    private static func listEvents(_ ref: StoreRef, from start: Date, to end: Date) throws -> [CalendarEvent] {
        let store = ref.store
        let calendars = store.calendars(for: .event)
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate).compactMap { event in
            Self.event(from: event)
        }
    }

    @MainActor
    private static func addEvent(_ ref: StoreRef, _ draft: CalendarEventDraft) throws -> CalendarEvent {
        let store = ref.store
        guard let calendar = store.calendars(for: .event).first(where: { $0.calendarIdentifier == draft.calendarID }) else {
            throw CalendarClientError.calendarNotFound
        }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.timeZone = TimeZone.current
        event.url = draft.url
        try store.save(event, span: .thisEvent, commit: true)
        guard let saved = Self.event(from: event) else { throw CalendarClientError.invalidEvent }
        return saved
    }

    @MainActor
    private static func moveEvent(_ ref: StoreRef, id: String, start: Date, end: Date) throws -> CalendarEvent {
        let store = ref.store
        guard let event = store.event(withIdentifier: id) else {
            throw CalendarClientError.eventNotFound
        }
        event.startDate = start
        event.endDate = end
        try store.save(event, span: .thisEvent, commit: true)
        guard let saved = Self.event(from: event) else { throw CalendarClientError.invalidEvent }
        return saved
    }

    @MainActor
    private static func deleteEvent(_ ref: StoreRef, id: String) throws {
        let store = ref.store
        guard let event = store.event(withIdentifier: id) else {
            throw CalendarClientError.eventNotFound
        }
        try store.remove(event, span: .thisEvent, commit: true)
    }

    private func requireFullAccess() throws {
        guard Self.access(from: EKEventStore.authorizationStatus(for: .event)) == .full else {
            throw CalendarClientError.accessDenied
        }
    }

    private static func access(from status: EKAuthorizationStatus) -> CalendarAccess {
        switch status {
        case .fullAccess, .authorized:
            return .full
        case .notDetermined:
            return .notDetermined
        case .denied, .restricted, .writeOnly:
            return .denied
        @unknown default:
            return .denied
        }
    }

    @MainActor
    private static func event(from event: EKEvent) -> CalendarEvent? {
        // Assign through optionals so this compiles whether the SDK imports the
        // property as `T`, `T?`, or `T!`.
        let start: Date? = event.startDate
        let end: Date? = event.endDate
        let identifier: String? = event.eventIdentifier
        guard let start, let end, let identifier, !identifier.isEmpty else { return nil }
        let rawTitle: String? = event.title
        let trimmed = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let owningCalendar: EKCalendar? = event.calendar
        let rawItemID: String? = event.calendarItemIdentifier
        return CalendarEvent(
            id: identifier,
            calendarID: owningCalendar?.calendarIdentifier ?? "",
            title: trimmed.nilIfEmpty ?? "Busy",
            start: start,
            end: end,
            url: event.url,
            calendarItemID: rawItemID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

private enum CalendarColorReader {
    static func color(from cgColor: CGColor?) -> CalendarColor? {
        guard let cgColor else { return nil }
        let rgb = cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil) ?? cgColor
        guard let components = rgb.components, components.count >= 3 else { return nil }
        return CalendarColor(
            red: Double(components[0]),
            green: Double(components[1]),
            blue: Double(components[2])
        )
    }
}

