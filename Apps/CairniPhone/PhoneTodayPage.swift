import SwiftUI
import UIKit
import CairnModel
import CairnQueue
import CairnSessions

/// The Today tab (spec-v2 §6): Up next, Needs Attention, Coming Up, Time to Start and In Progress,
/// all from the shared Today snapshot.
struct PhoneTodayPage: View {
    var model: PhoneLibraryModel

    @State private var sheet: PhoneSheet?

    private var today: TodaySnapshot { model.today }

    var body: some View {
        List {
            Section {
                EmptyView()
            } header: {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }

            if let next = today.nextSession {
                Section {
                    UpNextCard(model: model, session: next, row: row(for: next.itemID), present: present)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if !attentionRows.isEmpty {
                Section {
                    ForEach(attentionRows) { row in
                        if row.status?.kind != .missedSession {
                            BehindCell(model: model, row: row, present: present)
                        }
                        if let missed = missedSession(in: row) {
                            MissedCell(model: model, row: row, session: missed, present: present)
                        }
                    }
                } header: {
                    header("Needs Attention")
                }
            }

            if !comingUp.isEmpty {
                Section {
                    ForEach(comingUp) { session in
                        ComingUpCell(model: model, session: session, present: present)
                    }
                } header: {
                    header("Coming Up")
                }
            }

            if !today.startSoon.isEmpty {
                Section {
                    ForEach(today.startSoon) { start in
                        StartSoonCell(model: model, start: start)
                    }
                } header: {
                    header("Time to Start")
                }
            }

            Section {
                if today.rows.isEmpty {
                    Text("Nothing in progress.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(today.rows) { row in
                        InProgressCell(model: model, row: row, present: present)
                    }
                }
            } header: {
                header("In Progress")
            }

            if model.sessions.access == .notDetermined {
                Section {
                    Button("Allow Calendar Access") {
                        Task { await model.prepareSessions() }
                    }
                } footer: {
                    Text("Cairn reads your calendars on this iPhone to show sessions and find a free evening; nothing leaves the device.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { model.applicationBecameActive() }
        .sheet(item: $sheet) { sheet in
            PhoneSheetContent(model: model, sheet: sheet, present: present)
        }
    }

    private var attentionRows: [TodayRow] {
        today.rows.filter { $0.status != nil }
    }

    /// Coming Up: the three sessions after Up next.
    private var comingUp: [Session] {
        Array(today.laterSessions.prefix(3))
    }

    private func row(for itemID: UUID) -> TodayRow? {
        today.rows.first { $0.id == itemID }
    }

    private func missedSession(in row: TodayRow) -> Session? {
        switch row.action {
        case .catchUp(let missed, _): missed
        case .move(let missed, _): missed
        case nil: nil
        }
    }

    private func present(_ next: PhoneSheet) {
        if sheet == nil {
            sheet = next
        } else {
            // Let the open sheet finish closing before the next one opens.
            sheet = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                sheet = next
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }
}

/// The Up next card: session time, title, progress bar, Log Progress and Reschedule.
private struct UpNextCard: View {
    var model: PhoneLibraryModel
    let session: Session
    let row: TodayRow?
    let present: (PhoneSheet) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                "Up next · \(SessionFormatting.time(session.start))–\(SessionFormatting.time(session.end))",
                systemImage: "clock"
            )
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))

            Text(row?.title ?? session.title)
                .font(.title3.bold())
                .foregroundStyle(.white)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text("\(verb) · \(Self.relative(session, now: context.date))")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
            }

            if let row, let fraction = row.fractionComplete {
                TodayProgressBar(fraction: fraction, fill: .white, track: .white.opacity(0.3))
                HStack {
                    Text(row.progressText ?? "")
                    Spacer()
                    Text("\(Int((fraction * 100).rounded()))%")
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
            }

            HStack(spacing: 10) {
                if row?.position != nil {
                    Button("Log Progress") { present(.logProgress(session.itemID)) }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(Color.accentColor)
                }
                Button("Reschedule") { present(.reschedule(session)) }
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var verb: String {
        row.map { SessionTitle.verb(for: $0.type) } ?? "Session"
    }

    /// "in 1 h 18 min", "now", "until 22:30".
    static func relative(_ session: Session, now: Date) -> String {
        if session.start <= now {
            return "now, until \(SessionFormatting.time(session.end))"
        }
        let minutes = Int((session.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours >= 24 { return SessionFormatting.day(session.start) }
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }
}

/// A behind item: Add Session and Push Deadline.
private struct BehindCell: View {
    var model: PhoneLibraryModel
    let row: TodayRow
    let present: (PhoneSheet) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AttentionIcon(systemName: "exclamationmark.triangle.fill")
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    model.todayPath.append(row.id)
                } label: {
                    HStack(spacing: 4) {
                        Text(row.title).font(.body.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                Text(statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Add Session") { present(.addSession(row.id)) }
                    Button("Push Deadline") { present(.pushDeadline(row.id)) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
    }

    /// "Behind · would finish 28 Dec, due 30 Dec", without the missed-session part (it has its own cell).
    private var statusText: String {
        let text = row.status?.text ?? ""
        let withoutMissed = text.components(separatedBy: " · missed ").first ?? text
        return withoutMissed.replacingOccurrences(of: ": would finish", with: " · would finish")
    }
}

/// A missed session: Move to <next free evening>, plus the session menu.
private struct MissedCell: View {
    var model: PhoneLibraryModel
    let row: TodayRow
    let session: Session
    let present: (PhoneSheet) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AttentionIcon(systemName: "clock")
            VStack(alignment: .leading, spacing: 4) {
                Text("Missed \(SessionFormatting.weekdayAndTime(session.start))")
                    .font(.body.weight(.semibold))
                Text("\(row.title) · no progress logged")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let next = nextFree {
                        Button("Move to \(SessionFormatting.weekdayAndTime(next))") { move(to: next) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Reschedule") { present(.reschedule(session)) }
                            .buttonStyle(.borderedProminent)
                    }
                    SessionMenu(model: model, session: session, present: present) {
                        Image(systemName: "ellipsis")
                            .frame(width: 28, height: 20)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("More options")
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
    }

    private var nextFree: Date? {
        if case .move(_, let to?) = row.action { return to }
        return model.sessionChoices[session.id]?.nextFree
    }

    private func move(to date: Date) {
        Task {
            do {
                try await model.sessions.moveSession(
                    id: session.id,
                    to: date,
                    lengthMinutes: session.lengthMinutes,
                    usualTimeFallback: model.usualTimeFallback
                )
                model.showToast("Moved to \(SessionFormatting.day(date)), \(SessionFormatting.time(date))")
            } catch {
                model.showToast(error.localizedDescription)
            }
            model.refreshToday()
        }
    }
}

/// A later session: calendar-colour bar, time and weekday, title, day and length, and the "…" menu.
private struct ComingUpCell: View {
    var model: PhoneLibraryModel
    let session: Session
    let present: (PhoneSheet) -> Void

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(PhoneCalendarDot(color: calendarColor).fillColor)
                .frame(width: 4, height: 36)
            VStack(spacing: 0) {
                Text(SessionFormatting.time(session.start))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text(weekday)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.item(for: session.itemID)?.item.title ?? session.title)
                    .lineLimit(1)
                Text("\(SessionFormatting.day(session.start)) · \(SessionFormatting.length(minutes: session.lengthMinutes))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            SessionMenu(model: model, session: session, present: present) {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .accessibilityLabel("Session options")
        }
        .contextMenu {
            Button("Reschedule…", systemImage: "arrow.right") { present(.reschedule(session)) }
            Button("Choose a time…", systemImage: "calendar") { present(.chooseTime(session)) }
        }
    }

    private var calendarColor: CalendarColor? {
        model.sessions.calendars.first { $0.id == session.calendarID }?.color
    }

    private var weekday: String {
        String(SessionFormatting.weekdayAndTime(session.start).prefix(3))
    }
}

/// A queued item whose start-by date is close: tile, Start by, and Start.
private struct StartSoonCell: View {
    var model: PhoneLibraryModel
    let start: TodayStartSoon

    var body: some View {
        HStack(spacing: 12) {
            TypeTile(type: start.type)
            VStack(alignment: .leading, spacing: 2) {
                Text(start.title)
                    .lineLimit(2)
                Text("Start by \(Text(DeadlineEngine.shortDateString(start.startBy)).foregroundStyle(.orange))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Start") {
                model.start(start.id)
                model.showToast("Started \(start.title)")
            }
            .buttonStyle(.bordered)
        }
    }
}

/// An in-progress item: tile, title, progress and +1. Tapping the row opens Log Progress.
private struct InProgressCell: View {
    var model: PhoneLibraryModel
    let row: TodayRow
    let present: (PhoneSheet) -> Void

    var body: some View {
        HStack(spacing: 12) {
            TypeTile(type: row.type)
            Button {
                if row.position != nil { present(.logProgress(row.id)) }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if let text = row.progressText {
                        Text(text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let fraction = row.fractionComplete {
                        TodayProgressBar(fraction: fraction, fill: .accentColor, track: Color(uiColor: .tertiarySystemFill))
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let position = row.position {
                Button(PlusOneLabel.text(for: row.type, position: position)) {
                    model.plusOne(for: row.id)
                    model.showToast("Progress saved")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct AttentionIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(.orange, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct TodayProgressBar: View {
    let fraction: Double
    let fill: Color
    let track: Color

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(track)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(fill)
                        .frame(width: max(0, geo.size.width * fraction))
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
