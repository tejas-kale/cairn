import SwiftUI
import CairnModel
import CairnNotifications
import CairnSessions

/// The Settings window: five toolbar tabs, each a grouped form sized to its own content.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralSettingsTab(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
            NotificationsSettingsTab(model: model)
                .tabItem { Label("Notifications", systemImage: "bell") }
            SessionsSettingsTab(model: model)
                .tabItem { Label("Sessions", systemImage: "calendar") }
            SourcesSettingsTab(model: model)
                .tabItem { Label("Sources", systemImage: "folder") }
            ImportSettingsTab(model: model)
                .tabItem { Label("Import", systemImage: "square.and.arrow.down") }
        }
        .task {
            await model.sessions.prepare(usualTimeFallback: model.sessions.usualTimeFallback(in: model.snapshot.config))
        }
    }
}

/// Lays out one Settings tab: a grouped form at the window's width and its own content's height.
struct SettingsTabForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            content
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A number field with its label on the left and its unit after the field. No stepper.
struct SettingsNumberRow: View {
    let label: String
    var unit: String?
    let value: Binding<Int>
    var isDisabled = false

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                TextField(label, value: value, format: .number)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 56)
                    .disabled(isDisabled)
                if let unit {
                    Text(unit)
                        .foregroundStyle(.secondary)
                        .frame(width: 92, alignment: .leading)
                }
            }
        }
    }
}

/// A row label with a one-line caption under it.
struct SettingsRowLabel: View {
    let title: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    let model: AppModel

    private var pace: PaceSettings { model.snapshot.config.pace }
    private var isOpening: Bool { model.phase == .opening }

    private func paceBinding(_ keyPath: WritableKeyPath<PaceSettings, Int>, range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { pace[keyPath: keyPath] },
            set: { newValue in
                var updated = pace
                updated[keyPath: keyPath] = min(max(range.lowerBound, newValue), range.upperBound)
                model.updatePace(updated)
            }
        )
    }

    var body: some View {
        SettingsTabForm {
            Section {
                SettingsNumberRow(
                    label: "Pages",
                    unit: "per day",
                    value: paceBinding(\.pagesPerDay, range: 1...1000),
                    isDisabled: isOpening
                )
                SettingsNumberRow(
                    label: "Episodes",
                    unit: "per day",
                    value: paceBinding(\.episodesPerDay, range: 1...50),
                    isDisabled: isOpening
                )
                SettingsNumberRow(
                    label: "Lessons",
                    unit: "every 2 days",
                    value: paceBinding(\.lessonsPerTwoDays, range: 1...50),
                    isDisabled: isOpening
                )
                HStack {
                    Spacer()
                    Button("Reset to Defaults") {
                        model.updatePace(.default)
                    }
                    .disabled(isOpening || pace == .default)
                }
            } header: {
                Text("Pace")
            } footer: {
                Text("Cairn uses these to work out start-by dates from each item's length. Films and albums always count as 1 day.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Menu Bar") {
                Toggle("Show Today in the menu bar", isOn: Binding(
                    get: { model.showTodayInMenuBar },
                    set: { model.showTodayInMenuBar = $0 }
                ))
                .toggleStyle(.switch)

                Toggle("Open at login", isOn: Binding(
                    get: { model.openAtLogin },
                    set: { model.openAtLogin = $0 }
                ))
                .toggleStyle(.switch)
            }
        }
    }
}

// MARK: - Notifications

private struct NotificationsSettingsTab: View {
    let model: AppModel

    private var reminders: DeadlineReminderSettings { model.snapshot.config.deadlineReminders }
    private var isOpening: Bool { model.phase == .opening }

    private var remindersEnabled: Binding<Bool> {
        Binding(
            get: { reminders.enabled },
            set: { newValue in
                var updated = reminders
                updated.enabled = newValue
                model.updateDeadlineReminders(updated)
            }
        )
    }

    private var behindAlerts: Binding<Bool> {
        Binding(
            get: { model.snapshot.config.behindAlerts },
            set: { model.updateBehindAlerts($0) }
        )
    }

    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                let (hour, minute) = DeadlineReminderScheduler.parseTime(reminders.time)
                return Calendar.current.date(
                    from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute)
                ) ?? Date()
            },
            set: { newDate in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                var updated = reminders
                updated.time = DeadlineReminderScheduler.formatTime(
                    hour: components.hour ?? 9,
                    minute: components.minute ?? 0
                )
                model.updateDeadlineReminders(updated)
            }
        )
    }

    var body: some View {
        SettingsTabForm {
            Section("Alerts") {
                Toggle(isOn: remindersEnabled) {
                    SettingsRowLabel(
                        title: "Deadline reminders",
                        caption: "One notification on each queued item's start-by date"
                    )
                }
                .toggleStyle(.switch)
                .disabled(isOpening)

                Toggle(isOn: behindAlerts) {
                    SettingsRowLabel(
                        title: "Behind alerts",
                        caption: "When a deadline item eats into its slack, and again if it would miss"
                    )
                }
                .toggleStyle(.switch)
                .disabled(isOpening)

                DatePicker("Time", selection: reminderTime, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.field)
                    .disabled(isOpening || (!reminders.enabled && !model.snapshot.config.behindAlerts))
            }

            Section {
                Toggle("Also notify on this Mac", isOn: Binding(
                    get: { model.alsoNotifyOnThisMac },
                    set: { model.alsoNotifyOnThisMac = $0 }
                ))
                .toggleStyle(.switch)
            } header: {
                Text("This Mac")
            } footer: {
                Text("Your iPhone sends Cairn's notifications. Turn this on to get them on this Mac as well.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Sessions

private struct SessionsSettingsTab: View {
    let model: AppModel

    private var sessions: SessionsModel { model.sessions }
    private var isOpening: Bool { model.phase == .opening }
    private var fallback: ClockTime { sessions.usualTimeFallback(in: model.snapshot.config) }

    private var usualTimeLabel: String {
        if sessions.usualTime.isLearned {
            return "\(sessions.usualTime.time.display), learned from your sessions"
        }
        return fallback.display
    }

    private var lengthSelection: Binding<Int> {
        Binding(
            get: { model.snapshot.config.sessions.defaultLengthMinutes },
            set: { model.updateSessionLength(minutes: $0) }
        )
    }

    private var calendarSelection: Binding<String> {
        Binding(
            get: { sessions.selectedCalendarID ?? "" },
            set: { sessions.selectCalendar(id: $0) }
        )
    }

    private func amountBinding(_ keyPath: WritableKeyPath<SessionSettings, Int>, range: ClosedRange<Int>) -> Binding<Int> {
        Binding(
            get: { model.snapshot.config.sessions[keyPath: keyPath] },
            set: { model.updateAmountPerSession(keyPath, to: min(max(range.lowerBound, $0), range.upperBound)) }
        )
    }

    var body: some View {
        SettingsTabForm {
            Section {
                calendarRow

                Picker("Default length", selection: lengthSelection) {
                    ForEach(
                        SessionSettings.lengthOptions(including: model.snapshot.config.sessions.defaultLengthMinutes),
                        id: \.self
                    ) { minutes in
                        Text(SessionFormatting.length(minutes: minutes)).tag(minutes)
                    }
                }
                .pickerStyle(.menu)
                .disabled(isOpening)

                LabeledContent("Usual time") {
                    Text(usualTimeLabel)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Calendar")
            } footer: {
                Text("Sessions are ordinary events in this calendar, linked back to the item. Cairn reads your calendars on this Mac to find a free evening and warn about clashes. Nothing leaves the device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Amount per Session") {
                SettingsNumberRow(label: "Pages", value: amountBinding(\.pagesPerSession, range: 1...999), isDisabled: isOpening)
                SettingsNumberRow(label: "Episodes", value: amountBinding(\.episodesPerSession, range: 1...999), isDisabled: isOpening)
                SettingsNumberRow(label: "Lessons", value: amountBinding(\.lessonsPerSession, range: 1...999), isDisabled: isOpening)
            }
        }
    }

    @ViewBuilder
    private var calendarRow: some View {
        if sessions.isResolvingAccess && sessions.access != .full {
            LabeledContent("Calendar") {
                ProgressView()
                    .controlSize(.small)
            }
        } else if sessions.access == .denied {
            LabeledContent("Calendar") {
                Button("Open System Settings") {
                    CalendarPrivacySettings.open()
                }
            }
        } else if sessions.access != .full {
            LabeledContent("Calendar") {
                Button("Allow Calendar Access") {
                    Task { await sessions.requestAccess(usualTimeFallback: fallback) }
                }
                .disabled(isOpening)
            }
        } else if sessions.writableCalendars.isEmpty {
            LabeledContent("Calendar") {
                Text("No calendars")
                    .foregroundStyle(.secondary)
            }
        } else {
            Picker("Calendar", selection: calendarSelection) {
                ForEach(sessions.writableCalendars) { calendar in
                    HStack(spacing: 6) {
                        CalendarDot(color: calendar.color)
                        Text(calendar.title)
                    }
                    .tag(calendar.id)
                }
            }
            .pickerStyle(.menu)
            .disabled(isOpening)
        }
    }
}

// MARK: - Import

private struct ImportSettingsTab: View {
    let model: AppModel

    @State private var isConfirmingClear = false

    private var missingDetailsCount: Int { model.itemsMissingDetails.count }
    private var isImportDisabled: Bool { model.phase == .opening || model.isImporting }

    var body: some View {
        SettingsTabForm {
            Section {
                LabeledContent("Goodreads") {
                    HStack(spacing: 12) {
                        if model.isImporting {
                            ProgressView()
                                .controlSize(.small)
                            if let progress = model.importProgress {
                                Text("\(progress.processed)/\(progress.total)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("Import CSV…") {
                            model.promptAndImportGoodreadsCSV()
                        }
                        .disabled(isImportDisabled)
                    }
                }

                LabeledContent("IMDb") {
                    Button("Import CSVs…") {
                        model.promptAndImportIMDbCSVs()
                    }
                    .disabled(isImportDisabled)
                }

                if let report = model.lastImportReport {
                    LabeledContent("Last import") {
                        Text("\(report.addedCount) added, \(report.updatedCount) updated, \(report.reviewCount) for review")
                            .foregroundStyle(.secondary)
                    }
                }

                if !model.pendingReviewLists.isEmpty {
                    LabeledContent("Review list") {
                        HStack(spacing: 12) {
                            Text("\(model.pendingReviewRowCount) pending")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("Open…") {
                                model.openPendingReviewList()
                            }
                        }
                    }
                }
            } header: {
                Text("Import")
            } footer: {
                Text("Running an import again adds only new items and attempts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent {
                    HStack(spacing: 12) {
                        if let progress = model.backfillProgress {
                            ProgressView(value: Double(progress.processed), total: Double(progress.total))
                                .frame(width: 80)
                            Text("\(progress.processed)/\(progress.total)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Button("Backfill metadata") {
                            Task { await model.backfillMetadata(retryingTried: true) }
                        }
                        .disabled(model.phase == .opening || model.backfillProgress != nil || missingDetailsCount == 0)
                    }
                } label: {
                    SettingsRowLabel(
                        title: "Summaries and genres",
                        caption: missingDetailsCount == 1 ? "1 item missing" : "\(missingDetailsCount) items missing"
                    )
                }
            } header: {
                Text("Metadata")
            } footer: {
                Text("Fetches missing summaries and genres for matched items. Cairn also does this in the background when it opens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Ignored Items") {
                LabeledContent {
                    HStack(spacing: 12) {
                        Text("\(model.ignoredIDCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Clear…") {
                            isConfirmingClear = true
                        }
                        .disabled(model.phase == .opening || model.ignoredIDCount == 0)
                    }
                } label: {
                    SettingsRowLabel(title: "Ignored IDs", caption: "Deleted items that re-imports skip")
                }
            }
        }
        .confirmationDialog(
            "Clear \(model.ignoredIDCount) ignored IDs?",
            isPresented: $isConfirmingClear
        ) {
            Button("Clear", role: .destructive) {
                model.clearIgnoredIDs()
            }
        } message: {
            Text("The next import will add these deleted items again. This can't be undone.")
        }
    }
}
