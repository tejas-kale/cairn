import SwiftUI
import CairnLibrary
import CairnModel
import CairnQueue
import CairnSessions

/// The iPhone item page (spec-v2 §6): exact position and +1, the deadline and start-by date,
/// sessions, and Pause / Resume / Finish / Drop, all written to the shared library.
struct PhoneItemPage: View {
    var model: PhoneLibraryModel
    let itemID: UUID

    @State private var showingLogProgress = false
    @State private var confirmingFinish = false
    @State private var confirmingDrop = false
    @State private var sheet: PhoneSheet?

    var body: some View {
        if let stored = model.item(for: itemID) {
            content(stored.item)
        } else {
            ContentUnavailableView("Item not found", systemImage: "questionmark.folder")
        }
    }

    private func content(_ item: Item) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.title.bold())
                    if let subtitle = subtitle(item) {
                        Text(subtitle)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            }

            if let attempt = item.openAttempt {
                progressSection(item, attempt: attempt)
            }

            if let deadline = item.deadline {
                deadlineSection(item, deadline: deadline)
            }

            if item.openAttempt != nil || item.deadline != nil {
                sessionsSection(item)
            }

            if let attempt = item.openAttempt {
                Section {
                    if attempt.paused {
                        Button("Resume") { model.resume(itemID) }
                    } else {
                        Button("Pause") { model.pause(itemID) }
                    }
                    Button("Finish") { confirmingFinish = true }
                        .disabled(!item.canFinish)
                    Button("Drop", role: .destructive) { confirmingDrop = true }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingLogProgress) {
            if let position = item.progressPosition(pace: model.pace) {
                LogProgressSheet(title: item.title, type: item.type, position: position) { progress in
                    model.logProgress(progress, for: itemID)
                }
                .presentationDetents([.medium])
            }
        }
        .sheet(item: $sheet) { sheet in
            PhoneSheetContent(model: model, sheet: sheet, present: present)
        }
        .task(id: "\(itemID)-\(item.lastProgressLogged?.timeIntervalSince1970 ?? 0)") {
            await model.sessions.reload(item: item, usualTimeFallback: model.usualTimeFallback)
        }
        .confirmationDialog("Finish \(item.title) today?", isPresented: $confirmingFinish, titleVisibility: .visible) {
            Button("Finish") { model.finish(itemID) }
        }
        .confirmationDialog("Drop \(item.title) today?", isPresented: $confirmingDrop, titleVisibility: .visible) {
            Button("Drop", role: .destructive) { model.drop(itemID) }
        }
    }

    private func subtitle(_ item: Item) -> String? {
        let parts = [item.creator, item.year.map(String.init)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func progressSection(_ item: Item, attempt: Attempt) -> some View {
        Section("Progress") {
            if let position = item.progressPosition(pace: model.pace) {
                PositionField(position: position) { progress in
                    model.logProgress(progress, for: itemID)
                }
                HStack {
                    Text(startedText(attempt.start))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(PlusOneLabel.text(for: item.type, position: position)) {
                        model.plusOne(for: itemID)
                    }
                    .buttonStyle(.bordered)
                }
                Button("Log Progress…") { showingLogProgress = true }
            } else {
                Text(startedText(attempt.start))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func deadlineSection(_ item: Item, deadline: Deadline) -> some View {
        Section("Deadline") {
            LabeledContent("Finish by") {
                Text(deadlineText(deadline))
            }
            if let startBy = DeadlineEngine.startByDate(for: item, pace: model.pace) {
                LabeledContent("Start by", value: DeadlineEngine.shortDateString(startBy))
            }
            let behind = DeadlineEngine.behindStatus(for: item, pace: model.pace, today: .today())
            if let prompt = behind.prompt {
                VStack(alignment: .leading, spacing: 8) {
                    Label(prompt.explanation, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                    HStack(spacing: 8) {
                        Button("Add Session") { present(.addSession(itemID)) }
                        Button("Push Deadline") { present(.pushDeadline(itemID)) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    /// Missed and upcoming sessions from the calendar, each with its menu, and Add Session.
    @ViewBuilder
    private func sessionsSection(_ item: Item) -> some View {
        let sessions = model.sessions
        let isThisItem = sessions.trackedItemID == itemID
        Section("Sessions") {
            if isThisItem {
                ForEach(sessions.missedRows) { row in
                    HStack(spacing: 12) {
                        sessionTime(row.session.start)
                        Text("Missed")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Reschedule") { present(.reschedule(row.session)) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                ForEach(sessions.rows) { row in
                    HStack(spacing: 12) {
                        sessionTime(row.session.start)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(SessionFormatting.day(row.session.start))
                            Text(SessionFormatting.length(minutes: row.session.lengthMinutes))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        SessionMenu(model: model, session: row.session, choices: row, present: present) {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                        }
                        .accessibilityLabel("Session options")
                    }
                }
            }
            if sessions.access == .full {
                Button("Add Session", systemImage: "plus") { present(.addSession(itemID)) }
            } else if sessions.access == .notDetermined {
                Button("Allow Calendar Access") {
                    Task { await sessions.requestAccess(usualTimeFallback: model.usualTimeFallback) }
                }
            } else {
                Text("Cairn needs full calendar access for sessions. Turn it on in Settings › Privacy & Security › Calendars.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sessionTime(_ date: Date) -> some View {
        VStack(spacing: 0) {
            Text(SessionFormatting.time(date))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Text(String(SessionFormatting.weekdayAndTime(date).prefix(3)))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(width: 48)
    }

    private func present(_ next: PhoneSheet) {
        if sheet == nil {
            sheet = next
        } else {
            sheet = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                sheet = next
            }
        }
    }

    private func startedText(_ start: FuzzyDate) -> String {
        switch start {
        case let .day(year, month, day):
            "Started \(DeadlineEngine.shortDateString(CalendarDate(year: year, month: month, day: day)))"
        case .unknown:
            "Started"
        default:
            "Started \(start.rawString ?? "")"
        }
    }

    private func deadlineText(_ deadline: Deadline) -> String {
        let date = DeadlineEngine.shortDateString(deadline.date)
        guard let note = deadline.note, !note.isEmpty else { return date }
        return "\(date) · \(note)"
    }
}

/// The +1 button's title: "+30 pages", "+1 episode", "+1 lesson".
enum PlusOneLabel {
    static func text(for type: ItemType, position: ProgressPosition) -> String {
        let amount = position.plusOne
        let unit: String
        switch position.unit {
        case .page: unit = amount == 1 ? "page" : "pages"
        case .percent: unit = "%"
        case .minutes: unit = "min"
        case .seasonEpisode, .episodes: unit = amount == 1 ? "episode" : "episodes"
        case .lessons: unit = amount == 1 ? "lesson" : "lessons"
        }
        return unit == "%" ? "+\(amount)%" : "+\(amount) \(unit)"
    }
}

/// The exact-position row: type the number, press Return to save.
private struct PositionField: View {
    let position: ProgressPosition
    let onCommit: (AttemptProgress) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(position.label)
            Spacer()
            TextField(position.label, text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 90)
                .focused($focused)
                .onSubmit(commit)
                .toolbar {
                    if focused {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("Done", action: commit)
                        }
                    }
                }
            if let total = position.total {
                Text("of \(total)")
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { text = String(position.value) }
        .onChange(of: position.value) { _, value in
            if !focused { text = String(value) }
        }
    }

    private func commit() {
        focused = false
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), value != position.value else {
            text = String(position.value)
            return
        }
        onCommit(position.progress(at: value))
    }
}

/// The Log Progress sheet (spec-v2 §6): − / +, quick amounts, ✕ and ✓.
struct LogProgressSheet: View {
    let title: String
    let type: ItemType
    let position: ProgressPosition
    let onSave: (AttemptProgress) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: Int

    init(title: String, type: ItemType, position: ProgressPosition, onSave: @escaping (AttemptProgress) -> Void) {
        self.title = title
        self.type = type
        self.position = position
        self.onSave = onSave
        _value = State(initialValue: position.value)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(position.label)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
                HStack(spacing: 18) {
                    stepButton("−", by: -1)
                    Text("\(value)")
                        .font(.system(size: 48, weight: .bold))
                        .monospacedDigit()
                        .frame(minWidth: 120)
                        .contentTransition(.numericText())
                    stepButton("+", by: 1)
                }
                if let total = position.total {
                    Text("of \(total)")
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    ForEach(quickButtons, id: \.amount) { quick in
                        Button(quick.title) { step(by: quick.amount) }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 12)
                Spacer()
            }
            .padding()
            .navigationTitle("Log Progress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        onSave(position.progress(at: value))
                        dismiss()
                    }
                    .disabled(value == position.value)
                }
            }
        }
    }

    /// +10 and +a day for books, +1 for the others.
    private var quickButtons: [(title: String, amount: Int)] {
        if type == .book, position.unit == .page {
            return [("+10", 10), ("+\(position.plusOne) (a day)", position.plusOne)]
        }
        return position.quickAmounts.map { ("+\($0)", $0) }
    }

    private func stepButton(_ title: String, by amount: Int) -> some View {
        Button(title) { step(by: amount) }
            .font(.title)
            .frame(width: 48, height: 48)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
    }

    private func step(by amount: Int) {
        var next = max(0, value + amount)
        if let total = position.total {
            next = min(next, total)
        }
        withAnimation { value = next }
    }
}
