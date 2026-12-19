import AppKit
import SwiftUI
import CairnLibrary
import CairnModel
import CairnQueue
import CairnSessions

/// The menu bar icon: Cairn's symbol, with an orange dot while anything needs attention (spec-v2 §5).
struct TodayMenuBarIcon: View {
    let needsAttention: Bool

    var body: some View {
        Image(nsImage: Self.image(needsAttention: needsAttention))
            .accessibilityLabel(needsAttention ? "Cairn, needs attention" : "Cairn")
    }

    static func image(needsAttention: Bool) -> NSImage {
        let symbol = cairnSymbol()
        guard needsAttention else {
            symbol.isTemplate = true
            return symbol
        }
        let size = NSSize(width: symbol.size.width + 4, height: max(symbol.size.height, 16))
        let image = NSImage(size: size, flipped: false) { rect in
            // Draw the symbol in the menu bar's text colour for the current appearance.
            let tinted = NSImage(size: symbol.size, flipped: false) { symbolRect in
                symbol.draw(in: symbolRect)
                NSColor.labelColor.set()
                symbolRect.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(
                x: 0,
                y: (rect.height - symbol.size.height) / 2,
                width: symbol.size.width,
                height: symbol.size.height
            ))
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width - 7, y: rect.height - 7, width: 6, height: 6)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// The app icon's four stones as a one-colour silhouette, with a thin gap under each stone.
    static func cairnSymbol() -> NSImage {
        // Each stone's bounds in Design/AppIcon/fullbleed-1024.png (1024 px, y down), top stone first.
        let stones: [NSRect] = [
            NSRect(x: 403, y: 230, width: 213, height: 108),
            NSRect(x: 346, y: 330, width: 332, height: 122),
            NSRect(x: 288, y: 442, width: 448, height: 158),
            NSRect(x: 221, y: 582, width: 579, height: 203),
        ]
        let bounds = stones.reduce(stones[0]) { $0.union($1) }
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let context = NSGraphicsContext.current else { return false }
            let scale = min(rect.width / bounds.width, rect.height / bounds.height)
            let offset = NSPoint(
                x: (rect.width - bounds.width * scale) / 2,
                y: (rect.height - bounds.height * scale) / 2
            )
            func oval(_ stone: NSRect, inset: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(
                    x: offset.x + (stone.minX - bounds.minX) * scale,
                    y: offset.y + (stone.minY - bounds.minY) * scale,
                    width: stone.width * scale,
                    height: stone.height * scale
                ).insetBy(dx: inset, dy: inset))
            }
            // Bottom stone first. Each stone above clears a 1 pt gap so the stones read separately.
            NSColor.black.setFill()
            for stone in stones.reversed() {
                context.compositingOperation = .clear
                oval(stone, inset: -1).fill()
                context.compositingOperation = .sourceOver
                oval(stone, inset: 0).fill()
            }
            return true
        }
        image.accessibilityDescription = "Cairn"
        return image
    }
}

/// The Today panel (spec-v2 §5): header, the next session, and one row per in-progress item.
struct TodayPanel: View {
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    private var today: TodaySnapshot { model.today }
    private var fallback: ClockTime { model.sessions.usualTimeFallback(in: model.snapshot.config) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            if let offer = model.seriesFinishOffer {
                SeriesFinishRow(model: model, offer: offer)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }

            if let next = today.nextSession {
                NextSessionRow(model: model, session: next)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }

            Divider()
                .padding(.vertical, 4)

            if today.rows.isEmpty {
                Text(model.phase == .opening ? "Opening library…" : "Nothing in progress.")
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(today.rows) { row in
                            TodayItemRow(model: model, row: row, openItem: open)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                    }
                }
                .frame(maxHeight: 460)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 8)
        .frame(width: 340)
        .onAppear { model.refreshToday() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Today")
                .font(.title3.bold())
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .foregroundStyle(.secondary)
            Spacer()
            Menu {
                Button("Open Cairn") { openMain() }
                    .keyboardShortcut("o")
                SettingsLink {
                    Text("Settings…")
                }
                .keyboardShortcut(",")
                Divider()
                Button("Quit Cairn") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Cairn menu")
        }
    }

    private func openMain() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func open(_ id: UUID) {
        openMain()
        model.openItem(id: id)
    }
}

/// "21:00 Today · Read: The Brothers Karamazov · Next · in 1 h 18 min · until 22:30", with its "…" menu.
private struct NextSessionRow: View {
    let model: AppModel
    let session: Session

    @State private var choosing = false

    private var fallback: ClockTime { model.sessions.usualTimeFallback(in: model.snapshot.config) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(SessionFormatting.time(session.start))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                Text(SessionFormatting.day(session.start))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .lineLimit(1)
                Text("Next · \(Self.inTime(session.start)) · until \(SessionFormatting.time(session.end))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Section("Reschedule") {
                    Button("Next free evening") {
                        Task { try? await model.sessions.moveToNextFreeEvening(session, usualTimeFallback: fallback) }
                    }
                    Button("Tomorrow, same time") {
                        Task { try? await model.sessions.moveToTomorrow(session, usualTimeFallback: fallback) }
                    }
                    Button("Choose…") { choosing = true }
                }
                Divider()
                Button("Open in Calendar") {
                    CalendarPrivacySettings.openCalendar(calendarItemID: session.calendarItemID, at: session.start)
                }
                Divider()
                Button("Delete Session", role: .destructive) {
                    Task { await model.sessions.deleteSession(id: session.id, usualTimeFallback: fallback) }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Session options")
            .popover(isPresented: $choosing) {
                if let item = model.item(for: session.itemID)?.item {
                    SessionEditorPopover(model: model, item: item, mode: .move(session))
                }
            }
        }
    }

    /// "now", "in 18 min", "in 1 h 18 min", or the day for a later date.
    static func inTime(_ start: Date, now: Date = Date()) -> String {
        guard Calendar.current.isDate(start, inSameDayAs: now) else { return SessionFormatting.day(start) }
        guard start > now else { return "now" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded())
        if minutes < 60 { return "in \(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "in \(minutes / 60) h" : "in \(minutes / 60) h \(rest) min"
    }
}

/// One in-progress item: type tile, title (click to type the position), progress, +1, and
/// an orange status line with one action when it needs attention.
private struct TodayItemRow: View {
    let model: AppModel
    let row: TodayRow
    let openItem: (UUID) -> Void

    @State private var editingPosition = false
    @State private var addingSession = false
    @State private var pushingDeadline = false

    private var fallback: ClockTime { model.sessions.usualTimeFallback(in: model.snapshot.config) }
    private var stored: StoredItem? { model.item(for: row.id) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MacTypeTile(type: row.type)
            VStack(alignment: .leading, spacing: 3) {
                Button(row.title) { editingPosition = true }
                    .buttonStyle(.plain)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .disabled(row.position == nil)
                    .popover(isPresented: $editingPosition) {
                        if let position = row.position {
                            PositionPopover(position: position) { progress in
                                log(progress)
                            }
                        }
                    }
                if let progress = row.progressText {
                    Text(progress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let status = row.status {
                    Text(status.text)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    actionView
                }
            }
            Spacer(minLength: 4)
            if let position = row.position {
                Button(plusLabel(position)) { log(position.plusOneProgress) }
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private var actionView: some View {
        switch row.action {
        case .catchUp(let missed, let pushTo):
            Menu("Catch Up") {
                if let missed {
                    Button("Move missed session to next free evening") {
                        Task { try? await model.sessions.moveToNextFreeEvening(missed, usualTimeFallback: fallback) }
                    }
                }
                Button("Add Session…") { addingSession = true }
                    .disabled(model.sessions.selectedCalendar == nil)
                Button("Push Deadline…") { pushingDeadline = true }
                Divider()
                Button("Open in Cairn") { openItem(row.id) }
            }
            .menuStyle(.button)
            .controlSize(.small)
            .fixedSize()
            .popover(isPresented: $addingSession) {
                if let item = stored?.item {
                    SessionEditorPopover(model: model, item: item, mode: .add)
                }
            }
            .popover(isPresented: $pushingDeadline) {
                pushPopover(pushTo: pushTo)
            }
        case .move(let missed, let to):
            Button(to.map { "Move to \(SessionFormatting.weekdayAndTime($0))" } ?? "Move to next free evening") {
                Task {
                    if let to {
                        try? await model.sessions.moveSession(
                            id: missed.id,
                            to: to,
                            lengthMinutes: missed.lengthMinutes,
                            usualTimeFallback: fallback
                        )
                    } else {
                        try? await model.sessions.moveToNextFreeEvening(missed, usualTimeFallback: fallback)
                    }
                }
            }
            .controlSize(.small)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private func pushPopover(pushTo: CalendarDate) -> some View {
        if let stored, let deadline = stored.item.deadline {
            let behind = DeadlineEngine.behindStatus(for: stored.item, pace: model.snapshot.config.pace, today: .today())
            PushDeadlinePopover(
                model: model,
                item: stored.item,
                pushTo: pushTo,
                title: behind.prompt?.pushTitle ?? "Push deadline to \(DeadlineEngine.shortDateString(pushTo))?",
                message: behind.prompt?.pushReason ?? ""
            ) { _ in
                model.setDeadline(date: pushTo, note: deadline.note, for: stored)
            }
        }
    }

    private func log(_ progress: AttemptProgress) {
        guard let stored else { return }
        model.logProgress(progress, for: stored)
    }

    private func plusLabel(_ position: ProgressPosition) -> String {
        switch position.unit {
        case .percent: "+\(position.plusOne)%"
        case .minutes: "+\(position.plusOne) min"
        default: "+\(position.plusOne)"
        }
    }
}

/// Type the exact position: Return saves, Escape cancels.
private struct PositionPopover: View {
    let position: ProgressPosition
    let onSave: (AttemptProgress) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: Int
    @FocusState private var focused: Bool

    init(position: ProgressPosition, onSave: @escaping (AttemptProgress) -> Void) {
        self.position = position
        self.onSave = onSave
        _value = State(initialValue: position.value)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(position.label)
            TextField(position.label, value: $value, format: .number)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 70)
                .focused($focused)
                .onSubmit {
                    if value != position.value { onSave(position.progress(at: value)) }
                    dismiss()
                }
            if let total = position.total {
                Text("of \(total)")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .onAppear { focused = true }
        .onExitCommand { dismiss() }
    }
}

/// A rounded coloured square with the type's symbol, as in the mockups.
struct MacTypeTile: View {
    let type: ItemType

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch type {
        case .book: "book.closed"
        case .film: "film"
        case .series: "tv"
        case .album: "music.note"
        case .podcast: "waveform"
        case .course: "graduationcap"
        }
    }

    private var color: Color {
        switch type {
        case .book: Color(red: 46 / 255, green: 125 / 255, blue: 91 / 255)
        case .film: Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
        case .series: Color(red: 175 / 255, green: 82 / 255, blue: 222 / 255)
        case .album: Color(red: 255 / 255, green: 55 / 255, blue: 95 / 255)
        case .podcast: Color(red: 94 / 255, green: 92 / 255, blue: 230 / 255)
        case .course: Color(red: 0, green: 122 / 255, blue: 1)
        }
    }
}

/// "Finish the series?" in the panel, since +1 here can log a final episode while the main window is closed.
private struct SeriesFinishRow: View {
    let model: AppModel
    let offer: SeriesFinishOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Finish the series?")
                .font(.callout.weight(.semibold))
            Text("That was the last episode of \(offer.title).")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Finish") { model.confirmSeriesFinish() }
                    .buttonStyle(.borderedProminent)
                Button("Not Yet") { model.seriesFinishOffer = nil }
            }
            .controlSize(.small)
        }
    }
}
