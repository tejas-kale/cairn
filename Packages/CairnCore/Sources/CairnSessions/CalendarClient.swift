import Foundation

/// Whether Cairn may read and write the user's calendars.
public enum CalendarAccess: Equatable, Sendable {
    /// The system has not asked yet.
    case notDetermined
    /// Full access: Cairn can list events, find a free evening, and book a session.
    case full
    /// Access was denied, restricted, or limited to writing.
    case denied
}

/// sRGB components in `0...1`, used for the calendar's color dot.
public struct CalendarColor: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// One calendar the user can book a session in, or that can occupy an evening.
public struct CalendarRecord: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var color: CalendarColor?
    public var allowsContentModifications: Bool
    /// The calendar EventKit would use for a new event when the owner has not chosen one.
    public var isDefaultForNewEvents: Bool

    public init(
        id: String,
        title: String,
        color: CalendarColor?,
        allowsContentModifications: Bool,
        isDefaultForNewEvents: Bool
    ) {
        self.id = id
        self.title = title
        self.color = color
        self.allowsContentModifications = allowsContentModifications
        self.isDefaultForNewEvents = isDefaultForNewEvents
    }
}

/// An event in a range, whether or not it is one of Cairn's sessions.
public struct CalendarEvent: Identifiable, Hashable, Sendable {
    public var id: String
    public var calendarID: String
    public var title: String
    public var start: Date
    public var end: Date
    public var url: URL?
    /// EventKit's `calendarItemIdentifier`, when this event was read from EventKit.
    /// Calendar.app opens that event with `ical://ekevent/<calendarItemIdentifier>`.
    public var calendarItemID: String?

    public init(
        id: String,
        calendarID: String,
        title: String,
        start: Date,
        end: Date,
        url: URL?,
        calendarItemID: String? = nil
    ) {
        self.id = id
        self.calendarID = calendarID
        self.title = title
        self.start = start
        self.end = end
        self.url = url
        self.calendarItemID = calendarItemID
    }
}

/// Opens a booked session in Calendar. The event URL needs EventKit's calendar-item
/// identifier; without one, Calendar opens on the session's date.
public enum CalendarEventLink {
    public static func url(calendarItemID: String?, start: Date) -> URL? {
        let identifier = calendarItemID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !identifier.isEmpty {
            var components = URLComponents()
            components.scheme = "ical"
            components.host = "ekevent"
            components.path = "/" + identifier
            if let url = components.url, url.host == "ekevent" {
                return url
            }
        }
        let interval = Int(start.timeIntervalSinceReferenceDate)
        return URL(string: "calshow:\(interval)")
    }
}

/// A new event to add. The calendar client assigns the identifier.
public struct CalendarEventDraft: Hashable, Sendable {
    public var calendarID: String
    public var title: String
    public var start: Date
    public var end: Date
    public var url: URL?

    public init(calendarID: String, title: String, start: Date, end: Date, url: URL?) {
        self.calendarID = calendarID
        self.title = title
        self.start = start
        self.end = end
        self.url = url
    }
}

public enum CalendarClientError: Error, Equatable, Sendable {
    case accessDenied
    case calendarNotFound
    case eventNotFound
    case invalidEvent
}

extension CalendarClientError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .accessDenied:
            "Cairn needs full calendar access to book a session."
        case .calendarNotFound:
            "The calendar chosen in Settings is no longer available."
        case .eventNotFound:
            "That session is no longer in the calendar."
        case .invalidEvent:
            "The session needs a start time and a length."
        }
    }
}

/// Cancels a calendar-change observation. Released automatically when discarded.
public final class CalendarObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var invalidate: (@Sendable () -> Void)?

    public init(invalidate: @escaping @Sendable () -> Void) {
        self.invalidate = invalidate
    }

    public func cancel() {
        lock.lock()
        let action = invalidate
        invalidate = nil
        lock.unlock()
        action?()
    }

    deinit { cancel() }
}

/// Calendar access used by the session planner. EventKit is one implementation; tests use an in-memory fake.
///
/// Listing, adding, moving and deleting are the whole record of a session. Nothing about a booked
/// session is written to the library.
public protocol CalendarClient: Sendable {
    func authorizationStatus() async -> CalendarAccess
    /// Asks for full calendar access when the system has not granted it yet.
    func requestFullAccess() async throws -> Bool
    func listCalendars() async throws -> [CalendarRecord]
    /// Events that overlap `start ..< end`, from every calendar.
    func listEvents(from start: Date, to end: Date) async throws -> [CalendarEvent]
    func addEvent(_ draft: CalendarEventDraft) async throws -> CalendarEvent
    func moveEvent(id: String, start: Date, end: Date) async throws -> CalendarEvent
    func deleteEvent(id: String) async throws
    /// Called when an event is added, moved or deleted, including from Calendar.app.
    func observeChanges(_ handler: @escaping @Sendable () -> Void) -> CalendarObservation
}
