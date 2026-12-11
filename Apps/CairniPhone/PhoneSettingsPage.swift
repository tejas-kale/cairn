import SwiftUI
import UIKit
import UserNotifications
import CairnModel
import CairnNotifications
import CairnSessions

/// The Settings tab (spec-v2 §6, §8): notifications and reading sessions. No library location row:
/// the iPhone always reads iCloud Drive › Cairn.
struct PhoneSettingsPage: View {
    var model: PhoneLibraryModel

    @Environment(\.openURL) private var openURL
    @State private var notificationsDenied = false

    private var config: CairnConfig { model.config }
    private var reminders: DeadlineReminderSettings { config.deadlineReminders }
    private var sessions: SessionsModel { model.sessions }

    var body: some View {
        Form {
            Section {
                Toggle("Deadline reminders", isOn: Binding(
                    get: { reminders.enabled },
                    set: { enabled in
                        var updated = reminders
                        updated.enabled = enabled
                        model.updateDeadlineReminders(updated)
                    }
                ))
                Toggle("Behind alerts", isOn: Binding(
                    get: { config.behindAlerts },
                    set: { model.updateBehindAlerts($0) }
                ))
                DatePicker("Reminder time", selection: reminderTime, displayedComponents: .hourAndMinute)
                    .disabled(!reminders.enabled && !config.behindAlerts)
                if notificationsDenied {
                    Button("Notifications are off for Cairn. Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                }
            } header: {
                Text("Notifications")
            } footer: {
                Text("This iPhone sends Cairn’s notifications. Your Mac sends them too only if you turn that on in its Settings.")
            }

            Section {
                calendarRow
                Picker("Default length", selection: Binding(
                    get: { config.sessions.defaultLengthMinutes },
                    set: { model.updateSessionLength(minutes: $0) }
                )) {
                    ForEach(SessionSettings.lengthOptions(including: config.sessions.defaultLengthMinutes), id: \.self) { minutes in
                        Text(SessionFormatting.length(minutes: minutes)).tag(minutes)
                    }
                }
                LabeledContent("Usual time", value: usualTimeLabel)
                amountRow("Pages per session", keyPath: \.pagesPerSession, range: 1...999, step: 5)
                amountRow("Episodes per session", keyPath: \.episodesPerSession, range: 1...99)
                amountRow("Lessons per session", keyPath: \.lessonsPerSession, range: 1...99)
            } header: {
                Text("Reading Sessions")
            } footer: {
                Text("The usual time is learned from the sessions you book. Cairn reads your calendars on this iPhone to find a free evening; nothing leaves the device.")
            }
        }
        .disabled(!model.isReady)
        .task {
            await model.prepareSessions()
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsDenied = settings.authorizationStatus == .denied
        }
    }

    @ViewBuilder
    private var calendarRow: some View {
        switch sessions.access {
        case .full where sessions.writableCalendars.isEmpty:
            LabeledContent("Calendar", value: "No calendars")
        case .full:
            Picker("Calendar", selection: Binding(
                get: { sessions.selectedCalendarID ?? "" },
                set: { id in
                    sessions.selectCalendar(id: id)
                    model.refreshToday()
                }
            )) {
                ForEach(sessions.writableCalendars) { calendar in
                    Label {
                        Text(calendar.title)
                    } icon: {
                        Image(systemName: "circle.fill")
                            .foregroundStyle(PhoneCalendarDot(color: calendar.color).fillColor)
                    }
                    .tag(calendar.id)
                }
            }
            .pickerStyle(.navigationLink)
        case .denied:
            LabeledContent("Calendar") {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        case .notDetermined:
            LabeledContent("Calendar") {
                Button("Allow Access") {
                    Task {
                        await sessions.requestAccess(usualTimeFallback: model.usualTimeFallback)
                        model.refreshToday()
                    }
                }
            }
        }
    }

    private var usualTimeLabel: String {
        let usual = sessions.usualTime
        let time = usual.isLearned ? usual.time : model.usualTimeFallback
        return usual.isLearned ? "\(time.display), learned" : time.display
    }

    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                let (hour, minute) = DeadlineReminderScheduler.parseTime(reminders.time)
                return Calendar.current.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute)) ?? Date()
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                var updated = reminders
                updated.time = DeadlineReminderScheduler.formatTime(hour: components.hour ?? 9, minute: components.minute ?? 0)
                model.updateDeadlineReminders(updated)
            }
        )
    }

    private func amountRow(_ title: String, keyPath: WritableKeyPath<SessionSettings, Int>, range: ClosedRange<Int>, step: Int = 1) -> some View {
        let value = config.sessions[keyPath: keyPath]
        return Stepper(value: Binding(
            get: { value },
            set: { model.updateAmountPerSession(keyPath, to: $0) }
        ), in: range, step: step) {
            LabeledContent(title, value: "\(value)")
        }
    }
}
