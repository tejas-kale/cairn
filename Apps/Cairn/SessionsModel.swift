import Foundation
import Observation
import CairnModel
import CairnSessions

/// One upcoming session plus the reschedule choices its menu offers.
struct ItemSessionRow: Identifiable, Equatable {
    var session: Session
    var tomorrow: Date
    var tomorrowClash: String?
    var nextFree: Date

    var id: String { session.id }
}

/// Calendar-backed sessions for the Mac item page and Settings.
/// The calendar is the only record: reloading reads EventKit again, and nothing here is written to an item.
@MainActor
@Observable
final class SessionsModel {
    static let calendarIDDefaultsKey = "cairn.sessionCalendarID"

    private let client: any CalendarClient
    private let defaults: UserDefaults
    private var observation: CalendarObservation?
    private var accessResolution: Task<CalendarAccess, Never>?
    private var reloadToken = 0

    private(set) var access: CalendarAccess = .notDetermined
    private(set) var calendars: [CalendarRecord] = []
    private(set) var selectedCalendarID: String?
    private(set) var usualTime = UsualTime(time: .fallback, isLearned: false)
    private(set) var rows: [ItemSessionRow] = []
    /// The tracked item's missed sessions (spec-v2 §4): ended with no progress logged since they started.
    private(set) var missedRows: [ItemSessionRow] = []
    private(set) var trackedItemID: UUID?
    private var trackedItem: Item?
    private(set) var isResolvingAccess = false
    private(set) var isLoadingSessions = false
    private(set) var statusMessage: String?
    private var lastFallback: ClockTime = .fallback

    var selectedCalendar: CalendarRecord? {
        calendars.first { $0.id == selectedCalendarID }
    }

    var writableCalendars: [CalendarRecord] {
        calendars
            .filter(\.allowsContentModifications)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func usualTimeFallback(in config: CairnConfig) -> ClockTime {
        ClockTime.parse(config.sessions.usualTimeFallback)
    }

    init(client: any CalendarClient = EventKitCalendarClient(), defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        self.selectedCalendarID = defaults.string(forKey: Self.calendarIDDefaultsKey)
    }

    func prepare(usualTimeFallback fallback: ClockTime) async {
        lastFallback = fallback
        if !usualTime.isLearned {
            usualTime = UsualTime(time: fallback, isLearned: false)
        }
        isResolvingAccess = true
        defer { isResolvingAccess = false }
        access = await resolvedAccess(promptIfNeeded: true)
        guard access == .full else {
            calendars = []
            rows = []
            missedRows = []
            return
        }
        await loadCalendarsAndUsualTime()
        startObserving()
    }

    /// The Settings and item-page button. Prompts again when access is still undecided.
    func requestAccess(usualTimeFallback fallback: ClockTime) async {
        lastFallback = fallback
        isResolvingAccess = true
        defer { isResolvingAccess = false }
        _ = try? await client.requestFullAccess()
        access = await client.authorizationStatus()
        guard access == .full else { return }
        await loadCalendarsAndUsualTime()
        startObserving()
        if let trackedItem {
            await reload(item: trackedItem, usualTimeFallback: fallback)
        }
    }

    func selectCalendar(id: String) {
        guard writableCalendars.contains(where: { $0.id == id }) else { return }
        selectedCalendarID = id
        defaults.set(id, forKey: Self.calendarIDDefaultsKey)
    }

    func reload(item: Item, usualTimeFallback fallback: ClockTime) async {
        let itemID = item.id
        reloadToken += 1
        let token = reloadToken
        if trackedItemID != itemID {
            rows = []
            missedRows = []
        }
        trackedItemID = itemID
        trackedItem = item
        isLoadingSessions = true
        defer {
            if token == reloadToken {
                isLoadingSessions = false
            }
        }
        await prepare(usualTimeFallback: fallback)
        guard token == reloadToken, access == .full else { return }
        let planner = makePlanner()
        do {
            let sessions = try await planner.upcomingSessions(for: itemID)
            let missed = try await planner.missedSessions(for: item)
            guard token == reloadToken else { return }
            var built: [ItemSessionRow] = []
            var builtMissed: [ItemSessionRow] = []
            for session in missed {
                let tomorrow = planner.tomorrowSameTime(as: session.start)
                let clash = try await planner.clashingEventTitle(at: tomorrow, length: session.length, ignoring: session.id)
                let next = try await planner.nextFreeEvening(length: session.length, ignoring: session.id)
                guard token == reloadToken else { return }
                builtMissed.append(ItemSessionRow(session: session, tomorrow: tomorrow, tomorrowClash: clash, nextFree: next))
            }
            // A missed session has ended, so it is never also upcoming.
            let missedIDs = Set(missed.map(\.id))
            for session in sessions where !missedIDs.contains(session.id) && session.end > planner.now {
                let tomorrow = planner.tomorrowSameTime(as: session.start)
                let clash = try await planner.clashingEventTitle(
                    at: tomorrow,
                    length: session.length,
                    ignoring: session.id
                )
                let next = try await planner.nextFreeEvening(length: session.length, ignoring: session.id)
                guard token == reloadToken else { return }
                built.append(
                    ItemSessionRow(
                        session: session,
                        tomorrow: tomorrow,
                        tomorrowClash: clash,
                        nextFree: next
                    )
                )
            }
            let learned = try await planner.usualTime()
            guard token == reloadToken else { return }
            usualTime = learned
            rows = built
            missedRows = builtMissed
            statusMessage = nil
        } catch {
            guard token == reloadToken else { return }
            statusMessage = error.localizedDescription
        }
    }

    func nextFreeEvening(lengthMinutes: Int, usualTimeFallback fallback: ClockTime, ignoring eventID: String? = nil) async throws -> Date {
        lastFallback = fallback
        return try await makePlanner().nextFreeEvening(
            length: TimeInterval(lengthMinutes * 60),
            ignoring: eventID
        )
    }

    func clashTitle(at start: Date, lengthMinutes: Int, ignoring eventID: String? = nil) async -> String? {
        try? await makePlanner().clashingEventTitle(
            at: start,
            length: TimeInterval(lengthMinutes * 60),
            ignoring: eventID
        )
    }

    func addSession(
        itemID: UUID,
        type: ItemType,
        title: String,
        start: Date,
        lengthMinutes: Int,
        usualTimeFallback fallback: ClockTime
    ) async throws {
        lastFallback = fallback
        guard let calendarID = selectedCalendarID else { throw CalendarClientError.calendarNotFound }
        _ = try await makePlanner().addSession(
            itemID: itemID,
            type: type,
            itemTitle: title,
            start: start,
            length: TimeInterval(lengthMinutes * 60),
            calendarID: calendarID
        )
        await refreshAfterEdit(usualTimeFallback: fallback)
    }

    func moveSession(id: String, to start: Date, lengthMinutes: Int, usualTimeFallback fallback: ClockTime) async throws {
        lastFallback = fallback
        do {
            _ = try await makePlanner().moveSession(id: id, to: start, length: TimeInterval(lengthMinutes * 60))
        } catch {
            statusMessage = error.localizedDescription
            throw error
        }
        statusMessage = nil
        await refreshAfterEdit(usualTimeFallback: fallback)
    }

    func deleteSession(id: String, usualTimeFallback fallback: ClockTime) async {
        lastFallback = fallback
        do {
            try await makePlanner().deleteSession(id: id)
            statusMessage = nil
            await refreshAfterEdit(usualTimeFallback: fallback)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    /// Called after the calendar changes, so the Today view can rebuild.
    var onCalendarChange: (() -> Void)?

    /// The Today view's snapshot (spec-v2 §5). Without full calendar access it still shows
    /// progress and behind items, just no sessions. Never prompts for access.
    func todaySnapshot(items: [Item], pace: PaceSettings, usualTimeFallback fallback: ClockTime, now: Date = Date()) async -> TodaySnapshot {
        lastFallback = fallback
        var sessions: [Session] = []
        var nextFree: [String: Date] = [:]
        if await client.authorizationStatus() == .full {
            let planner = makePlanner(now: now)
            let start = Calendar.current.date(byAdding: .day, value: -SessionPlanner.missedLookbackDays, to: now) ?? now
            let end = Calendar.current.date(byAdding: .day, value: 60, to: now) ?? now
            sessions = (try? await planner.allSessions(from: start, to: end)) ?? []
            for item in items where item.status == .inProgress {
                for missed in SessionPlanner.missedSessions(sessions, item: item, now: now) {
                    nextFree[missed.id] = try? await planner.nextFreeEvening(length: missed.length, ignoring: missed.id)
                }
            }
            startObserving()
        }
        return TodaySnapshot.build(items: items, sessions: sessions, pace: pace, nextFreeEvenings: nextFree, now: now)
    }

    /// Next free evening, tomorrow same time and its clash for each session, for reschedule menus.
    /// Empty without full calendar access.
    func rescheduleChoices(for sessions: [Session], usualTimeFallback fallback: ClockTime) async -> [String: ItemSessionRow] {
        lastFallback = fallback
        guard await client.authorizationStatus() == .full else { return [:] }
        let planner = makePlanner()
        var choices: [String: ItemSessionRow] = [:]
        for session in sessions where choices[session.id] == nil {
            let tomorrow = planner.tomorrowSameTime(as: session.start)
            let clash = try? await planner.clashingEventTitle(at: tomorrow, length: session.length, ignoring: session.id)
            guard let next = try? await planner.nextFreeEvening(length: session.length, ignoring: session.id) else { continue }
            choices[session.id] = ItemSessionRow(session: session, tomorrow: tomorrow, tomorrowClash: clash, nextFree: next)
        }
        return choices
    }

    /// Moves a session to its next free evening, worked out now.
    func moveToNextFreeEvening(_ session: Session, usualTimeFallback fallback: ClockTime) async throws {
        let next = try await nextFreeEvening(lengthMinutes: session.lengthMinutes, usualTimeFallback: fallback, ignoring: session.id)
        try await moveSession(id: session.id, to: next, lengthMinutes: session.lengthMinutes, usualTimeFallback: fallback)
    }

    /// Moves a session to tomorrow at the same time.
    func moveToTomorrow(_ session: Session, usualTimeFallback fallback: ClockTime) async throws {
        let tomorrow = makePlanner().tomorrowSameTime(as: session.start)
        try await moveSession(id: session.id, to: tomorrow, lengthMinutes: session.lengthMinutes, usualTimeFallback: fallback)
    }

    /// The sessions `item` needs by `date`, and how many are booked by then (spec-v2 §4).
    func sessionsNeeded(for item: Item, settings: SessionSettings, before date: CalendarDate) async -> SessionsNeeded? {
        guard access == .full else { return nil }
        return try? await makePlanner().sessionsNeeded(for: item, settings: settings, before: date)
    }

    /// Books `count` sessions at successive next free evenings, at the usual time and default length.
    func addSessions(
        count: Int,
        for item: Item,
        lengthMinutes: Int,
        usualTimeFallback fallback: ClockTime
    ) async throws {
        lastFallback = fallback
        guard count > 0 else { return }
        guard let calendarID = selectedCalendarID else { throw CalendarClientError.calendarNotFound }
        do {
            try await makePlanner().addSessions(
                count: count,
                for: item,
                length: TimeInterval(lengthMinutes * 60),
                calendarID: calendarID
            )
            statusMessage = nil
        } catch {
            statusMessage = error.localizedDescription
            throw error
        }
        await refreshAfterEdit(usualTimeFallback: fallback)
    }

    /// Behind alert › Add Session: the next free evening at the usual time (spec-v2 §3). Asks for
    /// calendar access first if needed, without opening a window.
    func bookNextFreeEvening(for item: Item, lengthMinutes: Int, usualTimeFallback fallback: ClockTime) async throws {
        await prepare(usualTimeFallback: fallback)
        guard access == .full else { throw CalendarClientError.accessDenied }
        try await addSessions(count: 1, for: item, lengthMinutes: lengthMinutes, usualTimeFallback: fallback)
    }

    private func refreshAfterEdit(usualTimeFallback fallback: ClockTime) async {
        if let trackedItem {
            await reload(item: trackedItem, usualTimeFallback: fallback)
        } else if access == .full {
            usualTime = (try? await makePlanner().usualTime()) ?? usualTime
        }
    }

    private func resolvedAccess(promptIfNeeded: Bool) async -> CalendarAccess {
        if let accessResolution {
            return await accessResolution.value
        }
        let client = client
        let task = Task { () -> CalendarAccess in
            var status = await client.authorizationStatus()
            if status == .notDetermined && promptIfNeeded {
                _ = try? await client.requestFullAccess()
                status = await client.authorizationStatus()
            }
            return status
        }
        accessResolution = task
        let status = await task.value
        accessResolution = nil
        return status
    }

    private func loadCalendarsAndUsualTime() async {
        do {
            calendars = try await client.listCalendars()
            restoreCalendarSelection()
            usualTime = try await makePlanner().usualTime()
            statusMessage = nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func restoreCalendarSelection() {
        let writable = calendars.filter(\.allowsContentModifications)
        if let selectedCalendarID, writable.contains(where: { $0.id == selectedCalendarID }) {
            return
        }
        let chosen = writable.first(where: \.isDefaultForNewEvents)?.id ?? writable.first?.id
        selectedCalendarID = chosen
        if let chosen {
            defaults.set(chosen, forKey: Self.calendarIDDefaultsKey)
        }
    }

    private func startObserving() {
        guard observation == nil else { return }
        observation = client.observeChanges { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.onCalendarChange?()
                if let item = self.trackedItem {
                    await self.reload(item: item, usualTimeFallback: self.lastFallback)
                } else {
                    await self.prepare(usualTimeFallback: self.lastFallback)
                }
            }
        }
    }

    private func makePlanner(now: Date = Date()) -> SessionPlanner {
        SessionPlanner(client: client, calendar: .current, now: now, usualTimeFallback: lastFallback)
    }
}
