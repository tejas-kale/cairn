import SwiftUI
import UIKit
import CairnModel
import CairnQueue
import CairnSessions

/// What a Today or item-page sheet is open for.
enum PhoneSheet: Identifiable, Equatable {
    case logProgress(UUID)
    case addSession(UUID)
    case chooseTime(Session)
    case reschedule(Session)
    case pushDeadline(UUID)

    var id: String {
        switch self {
        case .logProgress(let id): "log-\(id)"
        case .addSession(let id): "add-\(id)"
        case .chooseTime(let session): "choose-\(session.id)"
        case .reschedule(let session): "reschedule-\(session.id)"
        case .pushDeadline(let id): "push-\(id)"
        }
    }
}

/// Presents whichever sheet `sheet` names. Shared by the Today tab and the item page.
struct PhoneSheetContent: View {
    var model: PhoneLibraryModel
    let sheet: PhoneSheet
    /// Opens another sheet once this one has closed (Reschedule › Choose a time…).
    let present: (PhoneSheet) -> Void

    var body: some View {
        switch sheet {
        case .logProgress(let id):
            if let item = model.item(for: id)?.item, let position = item.progressPosition(pace: model.pace) {
                LogProgressSheet(title: item.title, type: item.type, position: position) { progress in
                    model.logProgress(progress, for: id)
                    model.showToast("Progress saved")
                }
                .presentationDetents([.medium])
            }
        case .addSession(let id):
            if let item = model.item(for: id)?.item {
                SessionTimeSheet(model: model, item: item, existing: nil)
            }
        case .chooseTime(let session):
            if let item = model.item(for: session.itemID)?.item {
                SessionTimeSheet(model: model, item: item, existing: session)
            }
        case .reschedule(let session):
            RescheduleSheet(model: model, session: session, present: present)
                .presentationDetents([.medium])
        case .pushDeadline(let id):
            if let item = model.item(for: id)?.item, let pushTo = model.pushToDate(for: id) {
                PushDeadlineSheet(model: model, item: item, pushTo: pushTo)
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/// Add Session, or Choose a time… for an existing session (spec-v2 §6): graphical date, time,
/// length segments, the calendar from Settings, and a clash warning.
struct SessionTimeSheet: View {
    var model: PhoneLibraryModel
    let item: Item
    let existing: Session?

    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var day = Date()
    @State private var time = Date()
    @State private var lengthMinutes = 90
    @State private var clash: String?
    @State private var isSaving = false
    @State private var saveError: String?

    private static let lengths = [30, 60, 90, 120]
    private var calendar: Calendar { .current }
    private var sessions: SessionsModel { model.sessions }

    private var start: Date {
        let hm = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(
            bySettingHour: hm.hour ?? 21,
            minute: hm.minute ?? 0,
            second: 0,
            of: calendar.startOfDay(for: day)
        ) ?? day
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("\(SessionTitle.verb(for: item.type)): \(item.title)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                if sessions.access != .full {
                    CalendarAccessRow(model: model)
                } else {
                    Section {
                        DatePicker("Date", selection: $day, in: calendar.startOfDay(for: Date())..., displayedComponents: .date)
                            .datePickerStyle(.graphical)
                    }
                    Section {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Length")
                            Picker("Length", selection: $lengthMinutes) {
                                ForEach(Self.lengths, id: \.self) { minutes in
                                    Text(Self.shortLength(minutes)).tag(minutes)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        LabeledContent("Calendar") {
                            HStack(spacing: 6) {
                                PhoneCalendarDot(color: sessions.selectedCalendar?.color)
                                Text(sessions.selectedCalendar?.title ?? "None")
                            }
                        }
                    } footer: {
                        if let saveError {
                            Text(saveError).foregroundStyle(.red)
                        } else if let clash {
                            Text("Clashes with \(clash)").foregroundStyle(.orange)
                        } else if ready {
                            Text("Free in your calendar.")
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add Session" : "Reschedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        Task { await save() }
                    }
                    .disabled(!ready || isSaving || sessions.access != .full || sessions.selectedCalendar == nil)
                }
            }
            .task { await prepare() }
            .task(id: "\(start.timeIntervalSince1970)-\(lengthMinutes)") {
                guard ready else { return }
                clash = await sessions.clashTitle(at: start, lengthMinutes: lengthMinutes, ignoring: existing?.id)
            }
        }
    }

    private func prepare() async {
        await sessions.prepare(usualTimeFallback: model.usualTimeFallback)
        let initial: Date
        if let existing {
            initial = existing.start
            lengthMinutes = existing.lengthMinutes
        } else {
            lengthMinutes = model.config.sessions.defaultLengthMinutes
            initial = (try? await sessions.nextFreeEvening(
                lengthMinutes: lengthMinutes,
                usualTimeFallback: model.usualTimeFallback
            )) ?? Date()
        }
        day = initial
        time = initial
        ready = true
        clash = await sessions.clashTitle(at: start, lengthMinutes: lengthMinutes, ignoring: existing?.id)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let start = start
        do {
            if let existing {
                try await sessions.moveSession(
                    id: existing.id,
                    to: start,
                    lengthMinutes: lengthMinutes,
                    usualTimeFallback: model.usualTimeFallback
                )
                model.showToast("Moved to \(SessionFormatting.day(start)), \(SessionFormatting.time(start))")
            } else {
                try await sessions.addSession(
                    itemID: item.id,
                    type: item.type,
                    title: item.title,
                    start: start,
                    lengthMinutes: lengthMinutes,
                    usualTimeFallback: model.usualTimeFallback
                )
                model.showToast("Added \(SessionFormatting.day(start)), \(SessionFormatting.time(start))")
            }
            model.refreshToday()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// "30 min", "1 h", "1½ h", "2 h" for the segments.
    static func shortLength(_ minutes: Int) -> String {
        SessionFormatting.length(minutes: minutes)
            .replacingOccurrences(of: " hours", with: " h")
            .replacingOccurrences(of: " hour", with: " h")
    }
}

/// Reschedule (spec-v2 §6): Next free evening, Tomorrow same time (with a clash warning),
/// Choose a time…, and Delete Session.
struct RescheduleSheet: View {
    var model: PhoneLibraryModel
    let session: Session
    let present: (PhoneSheet) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var choices: ItemSessionRow?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.title)
                        Text("\(SessionFormatting.day(session.start)), \(SessionFormatting.time(session.start))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    .listRowBackground(Color.clear)
                }
                Section {
                    Button {
                        guard let choices else { return }
                        move(to: choices.nextFree)
                    } label: {
                        choiceLabel("Next free evening", detail: choices.map { describe($0.nextFree) })
                    }
                    .disabled(choices == nil)
                    Button {
                        guard let choices else { return }
                        move(to: choices.tomorrow)
                    } label: {
                        choiceLabel(
                            "Tomorrow, same time",
                            detail: choices.map { row in
                                SessionFormatting.time(row.tomorrow) + (row.tomorrowClash.map { " · clashes with \($0)" } ?? "")
                            },
                            warning: choices?.tomorrowClash != nil
                        )
                    }
                    .disabled(choices == nil)
                    Button {
                        dismiss()
                        present(.chooseTime(session))
                    } label: {
                        choiceLabel("Choose a time…", detail: nil)
                    }
                } footer: {
                    if let errorText { Text(errorText).foregroundStyle(.red) }
                }
                Section {
                    Button("Delete Session", role: .destructive) {
                        Task {
                            await model.sessions.deleteSession(id: session.id, usualTimeFallback: model.usualTimeFallback)
                            model.refreshToday()
                            model.showToast("Session deleted")
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Reschedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .task {
                if let cached = model.sessionChoices[session.id] {
                    choices = cached
                } else {
                    choices = await model.sessions
                        .rescheduleChoices(for: [session], usualTimeFallback: model.usualTimeFallback)[session.id]
                }
            }
        }
    }

    private func choiceLabel(_ title: String, detail: String?, warning: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(warning ? .orange : .secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    private func describe(_ date: Date) -> String {
        "\(SessionFormatting.day(date)), \(SessionFormatting.time(date))"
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
                model.refreshToday()
                model.showToast("Moved to \(describe(date))")
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

/// Push Deadline (spec-v2 §2, §4): old date → new date, the reason, the sessions-needed sentence,
/// Push and Add N Sessions, and Push Only.
struct PushDeadlineSheet: View {
    var model: PhoneLibraryModel
    let item: Item
    let pushTo: CalendarDate

    @Environment(\.dismiss) private var dismiss
    @State private var needs: SessionsNeeded?
    @State private var isWorking = false

    private var settings: SessionSettings { model.config.sessions }
    private var amount: Int { SessionNeeds.amountPerSession(for: item, settings: settings) }
    private var prompt: BehindPrompt? {
        DeadlineEngine.behindStatus(for: item, pace: model.pace, today: .today()).prompt
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: "calendar")
                        .font(.system(size: 44))
                        .foregroundStyle(.orange)
                        .padding(.top, 8)
                    if let deadline = item.deadline {
                        Text("\(DeadlineEngine.shortDateString(deadline.date)) → \(DeadlineEngine.shortDateString(pushTo))")
                            .font(.title2.bold())
                    }
                    if let prompt {
                        Text(prompt.pushReason)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if let needs {
                        Text(needs.sentence(amount: amount, unit: SessionNeeds.unitName(for: item, amount: amount)))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(spacing: 6) {
                        if let needs, needs.more > 0, model.sessions.selectedCalendar != nil {
                            Button {
                                Task { await pushAndAdd(needs.more) }
                            } label: {
                                Text("Push and Add \(needs.more) Sessions").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            Button {
                                pushOnly()
                            } label: {
                                Text("Push Only").frame(maxWidth: .infinity)
                            }
                            .controlSize(.large)
                        } else {
                            Button {
                                pushOnly()
                            } label: {
                                Text("Push Only").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                    }
                    .disabled(isWorking)
                    .padding(.top, 14)
                }
                .padding(.horizontal, 20)
            }
            .navigationTitle("Push Deadline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .task {
                needs = await model.sessions.sessionsNeeded(for: item, settings: settings, before: pushTo)
            }
        }
    }

    private func pushOnly() {
        // Booked sessions stay where they are (spec-v2 §4).
        model.setDeadline(pushTo, for: item.id)
        model.showToast("Deadline moved to \(DeadlineEngine.shortDateString(pushTo))")
        dismiss()
    }

    private func pushAndAdd(_ count: Int) async {
        isWorking = true
        defer { isWorking = false }
        model.setDeadline(pushTo, for: item.id)
        do {
            try await model.sessions.addSessions(
                count: count,
                for: item,
                lengthMinutes: settings.defaultLengthMinutes,
                usualTimeFallback: model.usualTimeFallback
            )
            let time = model.sessions.usualTime.time.display
            model.showToast("\(count) sessions added at \(time)")
        } catch {
            model.showToast("Deadline moved; sessions not added: \(error.localizedDescription)")
        }
        model.refreshToday()
        dismiss()
    }
}

/// A session's "…" menu (spec-v2 §6): the reschedule options, Open in Calendar and Delete Session.
struct SessionMenu<Label: View>: View {
    var model: PhoneLibraryModel
    let session: Session
    /// The item page's own choices; Today's come from the model.
    var choices: ItemSessionRow? = nil
    let present: (PhoneSheet) -> Void
    @ViewBuilder var label: () -> Label

    @Environment(\.openURL) private var openURL

    var body: some View {
        Menu {
            if let choices = choices ?? model.sessionChoices[session.id] {
                Button {
                    move(to: choices.nextFree)
                } label: {
                    Text("Next free evening")
                    Text("\(SessionFormatting.day(choices.nextFree)), \(SessionFormatting.time(choices.nextFree))")
                }
                Button {
                    move(to: choices.tomorrow)
                } label: {
                    Text("Tomorrow, \(SessionFormatting.time(choices.tomorrow))")
                    if let clash = choices.tomorrowClash {
                        Text("Clashes with \(clash)")
                    }
                }
            } else {
                Button("Reschedule…") { present(.reschedule(session)) }
            }
            Button("Choose…", systemImage: "calendar") { present(.chooseTime(session)) }
            Divider()
            Button("Open in Calendar", systemImage: "calendar") {
                // Calendar on iOS opens at the session's time; it has no link to a single event.
                if let url = CalendarEventLink.url(calendarItemID: nil, start: session.start) {
                    openURL(url)
                }
            }
            Button("Delete Session", systemImage: "xmark", role: .destructive) {
                Task {
                    await model.sessions.deleteSession(id: session.id, usualTimeFallback: model.usualTimeFallback)
                    model.refreshToday()
                    model.showToast("Session deleted")
                }
            }
        } label: {
            label()
        }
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

/// Shown where a sheet needs the calendar and Cairn does not have full access yet.
struct CalendarAccessRow: View {
    var model: PhoneLibraryModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            if model.sessions.access == .denied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else {
                Button("Allow Calendar Access") {
                    Task {
                        await model.sessions.requestAccess(usualTimeFallback: model.usualTimeFallback)
                        model.refreshToday()
                    }
                }
            }
        } footer: {
            Text("Sessions are ordinary events in your calendar. Cairn needs full calendar access to book them and find a free evening.")
        }
    }
}

struct PhoneCalendarDot: View {
    var color: CalendarColor?

    var body: some View {
        Circle()
            .fill(fillColor)
            .frame(width: 9, height: 9)
    }

    var fillColor: Color {
        guard let color else { return .accentColor }
        return Color(red: color.red, green: color.green, blue: color.blue)
    }
}
