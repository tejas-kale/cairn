import AppKit
import SwiftUI
import CairnLibrary
import CairnModel
import CairnImport
import CairnNotifications

struct SettingsView: View {
    let model: AppModel

    private var pace: PaceSettings {
        model.snapshot.config.pace
    }

    private var deadlineReminders: DeadlineReminderSettings {
        model.snapshot.config.deadlineReminders
    }

    private var deadlineRemindersEnabledBinding: Binding<Bool> {
        Binding(
            get: { deadlineReminders.enabled },
            set: { newValue in
                var updated = deadlineReminders
                updated.enabled = newValue
                model.updateDeadlineReminders(updated)
            }
        )
    }

    private var deadlineReminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                let (hour, minute) = DeadlineReminderScheduler.parseTime(deadlineReminders.time)
                return Calendar.current.date(
                    from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute)
                ) ?? Date()
            },
            set: { newDate in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let formatted = DeadlineReminderScheduler.formatTime(
                    hour: components.hour ?? 9,
                    minute: components.minute ?? 0
                )
                var updated = deadlineReminders
                updated.time = formatted
                model.updateDeadlineReminders(updated)
            }
        )
    }

    private func paceBinding(
        _ keyPath: WritableKeyPath<PaceSettings, Int>,
        range: ClosedRange<Int>
    ) -> Binding<Int> {
        Binding(
            get: { pace[keyPath: keyPath] },
            set: { newValue in
                var updated = pace
                updated[keyPath: keyPath] = min(max(range.lowerBound, newValue), range.upperBound)
                model.updatePace(updated)
            }
        )
    }

    @State private var videoSitesText: String = ""
    @State private var episodeSitesText: String = ""
    @State private var deepwellOnlySitesText: String = ""
    @State private var isSiteListsDirty = false

    private var parsedSiteLists: SiteLists {
        SiteLists(
            video: Self.parseHosts(videoSitesText),
            episode: Self.parseHosts(episodeSitesText),
            deepwellOnly: Self.parseHosts(deepwellOnlySitesText)
        )
    }

    var body: some View {
        Form {
            Section {
                paceRow(
                    "Pages per day",
                    range: 1...1000,
                    value: paceBinding(\.pagesPerDay, range: 1...1000)
                )
                paceRow(
                    "Episodes per day",
                    range: 1...50,
                    value: paceBinding(\.episodesPerDay, range: 1...50)
                )
                paceRow(
                    "Lessons every 2 days",
                    range: 1...50,
                    value: paceBinding(\.lessonsPerTwoDays, range: 1...50)
                )

                if pace != .default {
                    HStack {
                        Spacer()
                        Button("Reset to Defaults") {
                            model.updatePace(.default)
                        }
                        .disabled(model.phase == .opening)
                    }
                }
            } header: {
                Text("Pace")
            } footer: {
                Text("Used to work out start-by dates from each item's length. Films and albums always count as 1 day.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Deadline reminders", isOn: deadlineRemindersEnabledBinding)
                    .disabled(model.phase == .opening)

                DatePicker(
                    "Reminder time",
                    selection: deadlineReminderTimeBinding,
                    displayedComponents: .hourAndMinute
                )
                .disabled(model.phase == .opening || !deadlineReminders.enabled)
            } header: {
                Text("Deadline Reminders")
            } footer: {
                Text("Sends one local Mac notification on each queued item's start-by date. Nothing else notifies.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Folder") {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(model.clippingsFolderURL.path)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .multilineTextAlignment(.trailing)

                        HStack(spacing: 8) {
                            Button("Reset to Default") {
                                model.resetClippingsFolderToDefault()
                            }
                            .disabled(!model.isUsingCustomClippingsBookmark)

                            Button("Choose…") {
                                chooseClippingsFolder()
                            }
                        }
                    }
                }
            } header: {
                Text("Clippings Folder")
            } footer: {
                if let status = model.clippingsStatusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("Cairn reads Markdown frontmatter from this folder without modifying any notes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Folder") {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(model.deepwellFolderURL?.path ?? "Not chosen")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .multilineTextAlignment(.trailing)

                        HStack(spacing: 8) {
                            Button("Clear") {
                                model.clearDeepwellFolder()
                            }
                            .disabled(model.deepwellFolderURL == nil && !model.isUsingCustomDeepwellBookmark)

                            Button("Choose…") {
                                chooseDeepwellFolder()
                            }
                        }
                    }
                }
            } header: {
                Text("Deepwell Library Folder")
            } footer: {
                if let status = model.deepwellStatusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("Choose iCloud Drive › Deepwell. Cairn reads finished items without modifying Deepwell's library.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Video sites") {
                    TextField("youtube.com, youtu.be", text: $videoSitesText)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: videoSitesText) { _, _ in markDirtyIfChanged() }
                        .onSubmit { commitSiteListsIfDirty() }
                }

                LabeledContent("Episode sites") {
                    TextField("liberopodcast.com, pushkin.fm, npr.org", text: $episodeSitesText)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: episodeSitesText) { _, _ in markDirtyIfChanged() }
                        .onSubmit { commitSiteListsIfDirty() }
                }

                LabeledContent("Deepwell-only sites") {
                    TextField("substack.com, medium.com", text: $deepwellOnlySitesText)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: deepwellOnlySitesText) { _, _ in markDirtyIfChanged() }
                        .onSubmit { commitSiteListsIfDirty() }
                }

                HStack {
                    Button("Reset Defaults") {
                        let defaults = SiteLists.default
                        loadSiteLists(defaults)
                        model.updateSiteLists(defaults)
                        isSiteListsDirty = false
                    }
                    .disabled(model.phase == .opening || model.snapshot.config.siteLists == SiteLists.default && !isSiteListsDirty)

                    Spacer()

                    Button("Save") {
                        commitSiteListsIfDirty()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.phase == .opening || !isSiteListsDirty)
                }
            } header: {
                Text("Site-to-Kind Lists")
            } footer: {
                Text("Comma-separated hostnames stored in Cairn.yaml. Subdomains match automatically; everything else is classified as an article.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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
                        Button("Import Goodreads CSV…") {
                            model.promptAndImportGoodreadsCSV()
                        }
                        .disabled(model.phase == .opening || model.isImporting)
                    }
                }

                LabeledContent("IMDb") {
                    Button("Import IMDb CSVs…") {
                        model.promptAndImportIMDbCSVs()
                    }
                    .disabled(model.phase == .opening || model.isImporting)
                }

                if let report = model.lastImportReport {
                    LabeledContent("Last import") {
                        Text("\(report.addedCount) added, \(report.updatedCount) updated, \(report.reviewCount) for review")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !model.pendingReviewLists.isEmpty {
                    LabeledContent("Review list") {
                        HStack(spacing: 12) {
                            Text("\(model.pendingReviewRowCount) pending")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("Open Review List…") {
                                model.openPendingReviewList()
                            }
                        }
                    }
                }
                LabeledContent("Ignored IDs") {
                    HStack(spacing: 12) {
                        Text("\(model.ignoredIDCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Clear") {
                            model.clearIgnoredIDs()
                        }
                        .disabled(model.phase == .opening || model.ignoredIDCount == 0)
                    }
                }
            } header: {
                Text("Imports & Ignored IDs")
            } footer: {
                Text("Re-running an import adds only new items and attempts. Deleted items' external IDs are stored in Cairn.yaml so re-imports skip them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            loadSiteLists(model.snapshot.config.siteLists)
        }
        .onChange(of: model.snapshot.config.siteLists) { _, updated in
            if !isSiteListsDirty {
                loadSiteLists(updated)
            }
        }
        .onDisappear {
            commitSiteListsIfDirty()
        }
    }

    private func chooseClippingsFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Clippings Folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = model.clippingsFolderURL

        if panel.runModal() == .OK, let url = panel.url {
            model.setClippingsFolder(url)
        }
    }

    private func chooseDeepwellFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Deepwell Library Folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if let currentURL = model.deepwellFolderURL {
            panel.directoryURL = currentURL
        } else {
            let defaultURL = BookmarkStore.makeDefaultDeepwellURL()
            if FileManager.default.fileExists(atPath: defaultURL.path) {
                panel.directoryURL = defaultURL
            }
        }

        if panel.runModal() == .OK, let url = panel.url {
            model.setDeepwellFolder(url)
        }
    }

    private func loadSiteLists(_ lists: SiteLists) {
        videoSitesText = lists.video.joined(separator: ", ")
        episodeSitesText = lists.episode.joined(separator: ", ")
        deepwellOnlySitesText = lists.deepwellOnly.joined(separator: ", ")
        isSiteListsDirty = false
    }

    private func markDirtyIfChanged() {
        isSiteListsDirty = parsedSiteLists != model.snapshot.config.siteLists
    }

    private func commitSiteListsIfDirty() {
        guard isSiteListsDirty, model.phase != .opening else { return }
        let updated = parsedSiteLists
        model.updateSiteLists(updated)
        loadSiteLists(updated)
    }

    private static func parseHosts(_ text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for token in text.components(separatedBy: CharacterSet(charactersIn: ",\n")) {
            let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { continue }
            result.append(cleaned)
        }
        return result
    }

    @ViewBuilder
    private func paceRow(
        _ label: String,
        range: ClosedRange<Int>,
        value: Binding<Int>
    ) -> some View {
        LabeledContent(label) {
            HStack(spacing: 8) {
                TextField(label, value: value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 64)
                    .disabled(model.phase == .opening)

                Stepper(label, value: value, in: range)
                    .labelsHidden()
                    .disabled(model.phase == .opening)
            }
        }
    }
}
