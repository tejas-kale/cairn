import AppKit
import SwiftUI
import CairnLibrary
import CairnModel
import CairnSessions

/// Missed and upcoming sessions on the Mac item page, with Add Session and a per-session reschedule menu.
struct ItemSessionsSection: View {
    let model: AppModel
    let stored: StoredItem

    @State private var showingAdd = false
    @State private var movingSession: Session?

    private var sessions: SessionsModel { model.sessions }
    private var item: Item { stored.item }
    private var fallback: ClockTime {
        sessions.usualTimeFallback(in: model.snapshot.config)
    }
    private var rows: [ItemSessionRow] {
        guard sessions.trackedItemID == stored.id else { return [] }
        return sessions.rows
    }
    private var missedRows: [ItemSessionRow] {
        guard sessions.trackedItemID == stored.id else { return [] }
        return sessions.missedRows
    }
    /// Reload when the item changes, and when progress is logged (it can clear a missed session).
    private var reloadID: String {
        "\(stored.id.uuidString)-\(item.lastProgressLogged?.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Sessions")
                    .font(.headline)
                Spacer()
                if let calendar = sessions.selectedCalendar {
                    HStack(spacing: 5) {
                        CalendarDot(color: calendar.color)
                        Text(calendar.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    movingSession = nil
                    showingAdd = true
                } label: {
                    Label("Add Session", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .disabled(sessions.selectedCalendar == nil)
                .popover(isPresented: $showingAdd, arrowEdge: .top) {
                    SessionEditorPopover(model: model, item: item, mode: .add)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                if sessions.isResolvingAccess && sessions.access != .full {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.vertical, 6)
                } else if sessions.access != .full {
                    Text("Cairn needs full calendar access to book sessions and warn about clashes. Calendar data stays on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    accessButton
                        .padding(.bottom, 4)
                } else if sessions.isLoadingSessions && rows.isEmpty && missedRows.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.vertical, 6)
                } else if rows.isEmpty && missedRows.isEmpty {
                    Text("No sessions booked. Sessions are events in your \(sessions.selectedCalendar?.title ?? "calendar") calendar.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(Array(missedRows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Divider()
                        }
                        missedRow(row)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 || !missedRows.isEmpty {
                            Divider()
                        }
                        sessionRow(row)
                    }
                }

                if let status = sessions.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        }
        .task(id: reloadID) {
            await sessions.reload(item: item, usualTimeFallback: fallback)
        }
    }

    @ViewBuilder
    private var accessButton: some View {
        if sessions.access == .denied {
            Button("Open System Settings") {
                CalendarPrivacySettings.open()
            }
            .buttonStyle(.bordered)
        } else {
            Button("Allow Calendar Access") {
                Task { await sessions.requestAccess(usualTimeFallback: fallback) }
            }
            .buttonStyle(.bordered)
        }
    }

    private func sessionRow(_ row: ItemSessionRow) -> some View {
        HStack(spacing: 10) {
            Text(SessionFormatting.time(row.session.start))
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 48, alignment: .leading)
            Text(SessionFormatting.day(row.session.start))
            Text("· \(SessionFormatting.length(minutes: row.session.lengthMinutes))")
                .foregroundStyle(.secondary)
            Spacer()
            sessionMenu(row)
        }
        .padding(.vertical, 6)
        .popover(
            isPresented: Binding(
                get: { movingSession?.id == row.session.id },
                set: { if !$0 { movingSession = nil } }
            ),
            arrowEdge: .top
        ) {
            SessionEditorPopover(model: model, item: item, mode: .move(row.session))
        }
    }

    /// A missed session: "missed" capsule and a split button, Move to <next free evening> ▾ (spec-v2 §4).
    private func missedRow(_ row: ItemSessionRow) -> some View {
        HStack(spacing: 10) {
            Text(SessionFormatting.time(row.session.start))
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(width: 48, alignment: .leading)
            Text("\(SessionFormatting.day(row.session.start)) · \(SessionFormatting.length(minutes: row.session.lengthMinutes))")
                .foregroundStyle(.secondary)
            StatusCapsule(title: "missed")
            Spacer()
            Menu {
                Button {
                    Task { await move(row.session, to: row.tomorrow, lengthMinutes: row.session.lengthMinutes) }
                } label: {
                    Text("Tomorrow, same time")
                    if let clash = row.tomorrowClash {
                        Text("Clashes with \(clash)")
                            .foregroundStyle(.orange)
                    }
                }
                Button("Choose…") {
                    showingAdd = false
                    movingSession = row.session
                }
                Divider()
                Button("Delete", role: .destructive) {
                    Task { await sessions.deleteSession(id: row.session.id, usualTimeFallback: fallback) }
                }
            } label: {
                Text("Move to \(SessionFormatting.weekdayAndTime(row.nextFree))")
            } primaryAction: {
                Task { await move(row.session, to: row.nextFree, lengthMinutes: row.session.lengthMinutes) }
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.vertical, 6)
        .popover(
            isPresented: Binding(
                get: { movingSession?.id == row.session.id },
                set: { if !$0 { movingSession = nil } }
            ),
            arrowEdge: .top
        ) {
            SessionEditorPopover(model: model, item: item, mode: .move(row.session))
        }
    }

    private func sessionMenu(_ row: ItemSessionRow) -> some View {
        Menu {
            Section("Reschedule") {
                Button {
                    Task { await move(row.session, to: row.tomorrow, lengthMinutes: row.session.lengthMinutes) }
                } label: {
                    Text("Tomorrow, \(SessionFormatting.time(row.tomorrow))")
                    if let clash = row.tomorrowClash {
                        Text("Clashes with \(clash)")
                            .foregroundStyle(.orange)
                    }
                }
                Button {
                    Task { await move(row.session, to: row.nextFree, lengthMinutes: row.session.lengthMinutes) }
                } label: {
                    Text("Next free evening")
                    Text("\(SessionFormatting.day(row.nextFree)), \(SessionFormatting.time(row.nextFree))")
                }
                Button("Choose…") {
                    showingAdd = false
                    movingSession = row.session
                }
            }
            Divider()
            Button("Open in Calendar") {
                CalendarPrivacySettings.openCalendar(
                    calendarItemID: row.session.calendarItemID,
                    at: row.session.start
                )
            }
            Divider()
            Button("Delete Session", role: .destructive) {
                Task { await sessions.deleteSession(id: row.session.id, usualTimeFallback: fallback) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 24, height: 18)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Session options")
    }

    private func move(_ session: Session, to start: Date, lengthMinutes: Int) async {
        do {
            try await sessions.moveSession(id: session.id, to: start, lengthMinutes: lengthMinutes, usualTimeFallback: fallback)
        } catch {
            // The model already surfaces the calendar error.
        }
    }
}

struct SessionEditorPopover: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    let item: Item
    let mode: Mode

    @State private var ready = false
    @State private var day = Date()
    @State private var minuteOfDay = 21 * 60
    @State private var lengthMinutes = 90
    @State private var clash: String?
    @State private var isSaving = false
    @State private var saveError: String?

    private var calendar: Calendar { .current }
    private var fallback: ClockTime {
        model.sessions.usualTimeFallback(in: model.snapshot.config)
    }
    private var minimumDay: Date {
        calendar.startOfDay(for: Date())
    }
    private var lengthOptions: [Int] {
        SessionSettings.lengthOptions(including: lengthMinutes)
    }
    private var start: Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = minuteOfDay / 60
        parts.minute = minuteOfDay % 60
        parts.second = 0
        return calendar.date(from: parts) ?? day
    }
    private var proposalID: String {
        "\(Int(calendar.startOfDay(for: day).timeIntervalSinceReferenceDate))-\(minuteOfDay)-\(lengthMinutes)-\(ready)"
    }

    enum Mode {
        case add
        case move(Session)

        var title: String {
            switch self {
            case .add: "Add Session"
            case .move: "Reschedule Session"
            }
        }

        var confirmTitle: String {
            switch self {
            case .add: "Add Session"
            case .move: "Move Session"
            }
        }

        var ignoring: String? {
            if case .move(let session) = self { return session.id }
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(mode.title)
                .font(.headline)
            Text(SessionTitle.make(type: item.type, title: item.title))
                .font(.callout)
                .foregroundStyle(.secondary)

            if ready {
                DatePicker(
                    "Date",
                    selection: $day,
                    in: minimumDay...,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()

                HStack {
                    Text("Time")
                    Spacer()
                    Text(SessionFormatting.time(start))
                        .monospacedDigit()
                        .frame(minWidth: 48)
                    Stepper(
                        "Time",
                        onIncrement: { minuteOfDay = min(23 * 60 + 45, minuteOfDay + 15) },
                        onDecrement: { minuteOfDay = max(0, minuteOfDay - 15) }
                    )
                    .labelsHidden()
                }

                HStack {
                    Text("Length")
                    Spacer()
                    Picker("Length", selection: $lengthMinutes) {
                        ForEach(lengthOptions, id: \.self) { minutes in
                            Text(SessionFormatting.length(minutes: minutes)).tag(minutes)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }

                HStack {
                    Text("Calendar")
                    Spacer()
                    if let chosen = model.sessions.selectedCalendar {
                        HStack(spacing: 6) {
                            CalendarDot(color: chosen.color)
                            Text(chosen.title)
                        }
                    }
                }

                if let clash {
                    Label("Clashes with \(clash)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if let saveError {
                    Text(saveError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                    Button(mode.confirmTitle) {
                        Task { await save() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving || model.sessions.selectedCalendar == nil)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(16)
        .frame(width: 328)
        .task { await loadDefault() }
        .task(id: proposalID) { await refreshClash() }
    }

    private func loadDefault() async {
        let defaultLength = model.snapshot.config.sessions.defaultLengthMinutes
        let initial: Date
        let length: Int
        switch mode {
        case .add:
            length = defaultLength > 0 ? defaultLength : 90
            initial = (try? await model.sessions.nextFreeEvening(lengthMinutes: length, usualTimeFallback: fallback))
                ?? calendar.date(byAdding: .day, value: 1, to: Date())
                ?? Date()
        case .move(let session):
            length = session.lengthMinutes
            initial = session.start
        }
        lengthMinutes = length
        let minutes = min(23 * 60 + 45, max(0, clockMinutes(initial)))
        minuteOfDay = minutes
        let startOfChosenDay = calendar.startOfDay(for: initial)
        day = max(startOfChosenDay, minimumDay)
        ready = true
    }

    private func refreshClash() async {
        guard ready else { return }
        let proposed = start
        let minutes = lengthMinutes
        let ignoring = mode.ignoring
        let title = await model.sessions.clashTitle(
            at: proposed,
            lengthMinutes: minutes,
            ignoring: ignoring
        )
        guard !Task.isCancelled else { return }
        clash = title
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            switch mode {
            case .add:
                try await model.sessions.addSession(
                    itemID: item.id,
                    type: item.type,
                    title: item.title,
                    start: start,
                    lengthMinutes: lengthMinutes,
                    usualTimeFallback: fallback
                )
            case .move(let session):
                try await model.sessions.moveSession(
                    id: session.id,
                    to: start,
                    lengthMinutes: lengthMinutes,
                    usualTimeFallback: fallback
                )
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func clockMinutes(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 21) * 60 + (parts.minute ?? 0)
    }
}

struct CalendarDot: View {
    var color: CalendarColor?

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 9, height: 9)
    }

    private var tint: Color {
        guard let color else { return .accentColor }
        return Color(red: color.red, green: color.green, blue: color.blue)
    }
}

enum CalendarPrivacySettings {
    static func open() {
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars")
        if let url {
            NSWorkspace.shared.open(url)
        }
    }

    /// Opens the session's event. Without a calendar-item identifier, Calendar opens on that date.
    static func openCalendar(calendarItemID: String?, at date: Date) {
        guard let url = CalendarEventLink.url(calendarItemID: calendarItemID, start: date) else { return }
        NSWorkspace.shared.open(url)
    }
}

enum SessionFormatting {
    /// "Tue 21:00", for Move to buttons.
    static func weekdayAndTime(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE"
        return "\(formatter.string(from: date)) \(time(date, calendar: calendar))"
    }

    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return String(format: "%02d:%02d", hour, minute)
    }

    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), day == tomorrow {
            return "Tomorrow"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date)
    }

    static func length(minutes: Int) -> String {
        switch minutes {
        case 30: return "30 min"
        case 60: return "1 hour"
        case 90: return "1½ hours"
        case 120: return "2 hours"
        default:
            if minutes > 0, minutes % 60 == 0 {
                let hours = minutes / 60
                return hours == 1 ? "1 hour" : "\(hours) hours"
            }
            return "\(minutes) min"
        }
    }
}
