import AppKit
import SwiftUI
import CairnLibrary
import CairnModel
import CairnSessions
import CairnQueue

struct ItemDetailView: View {
    let model: AppModel
    let itemID: UUID

    @State private var selectedBookFormat: AttemptFormat = .paper
    @State private var selectedQueuePlacement: QueuePlacement = .bottom
    @State private var showingProgressPopover = false
    @State private var showingSeasonPopover = false
    @State private var showingFinishPopover = false
    @State private var showingDropPopover = false
    @State private var showingDeadlinePopover = false
    @State private var showingPushDeadlinePopover = false
    @State private var showingAddSessionPopover = false
    /// After Push Only: the shortfall for the new date, shown until Done (spec-v2 §4).
    @State private var pushedNeeds: PushedNeeds?

    private var stored: StoredItem? {
        model.item(for: itemID)
    }

    var body: some View {
        Group {
            if let stored {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        LibraryStatusBanners(model: model)
                        headerSection(stored: stored)
                        Divider()
                        actionsSection(stored: stored)
                        Divider()
                        deadlineSection(stored: stored)
                        Divider()
                        ItemSessionsSection(model: model, stored: stored)
                        Divider()
                        metadataSection(stored: stored)
                        Divider()
                        attemptsSection(item: stored.item)
                        Divider()
                        notesSection(stored: stored)
                    }
                    .padding(24)
                    .frame(maxWidth: 820, alignment: .leading)
                }
                .navigationTitle(stored.item.title)
            } else {
                ContentUnavailableView(
                    "Item not found",
                    systemImage: "doc.questionmark",
                    description: Text("This item is no longer in the library.")
                )
            }
        }
    }

    @ViewBuilder
    private func headerSection(stored: StoredItem) -> some View {
        let item = stored.item
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.title)
                    .font(.largeTitle.weight(.semibold))
                    .textSelection(.enabled)

                Spacer()

                Text(item.type.displayName)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())

                StatusBadge(status: item.status)
            }

            HStack(spacing: 10) {
                if let creator = item.creator, !creator.isEmpty {
                    Text(creator)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                if let year = item.year {
                    Text(String(year))
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 16) {
                RatingRow(rating: item.rating) { stars in
                    model.rate(stars: stars, for: stored)
                }
                if let deadline = item.deadline {
                    Label {
                        Text(deadlineSummaryText(deadline, for: item))
                    } icon: {
                        Image(systemName: "calendar.badge.clock")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func actionsSection(stored: StoredItem) -> some View {
        let item = stored.item
        VStack(alignment: .leading, spacing: 12) {
            Text("Progress & Attempts")
                .font(.headline)

            if item.canStartNewAttempt {
                HStack(spacing: 12) {
                    if item.type == .book {
                        Picker("Format", selection: $selectedBookFormat) {
                            ForEach(AttemptFormat.standardBookFormats, id: \.self) { format in
                                Text(format.displayName).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 280)
                    }

                    Button {
                        model.startAttempt(
                            for: stored,
                            format: item.type == .book ? selectedBookFormat : nil
                        )
                    } label: {
                        Label("Start", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    if item.type == .series, item.canLogEpisode {
                        // A queued series: logging an episode starts the attempt on the entry's date.
                        logEpisodeButton(item: item, stored: stored)
                    }
                }
            }

            if item.canQueueAgain {
                HStack(spacing: 12) {
                    Picker("Queue placement", selection: $selectedQueuePlacement) {
                        ForEach(QueuePlacement.allCases) { placement in
                            Text(placement.displayName).tag(placement)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 220)

                    Button {
                        model.queueAgain(for: stored, placement: selectedQueuePlacement)
                    } label: {
                        Label("Queue again", systemImage: "text.badge.plus")
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let openAttempt = item.openAttempt {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Label("Started \(openAttempt.start.displayWithPrecision)", systemImage: "clock")
                            .foregroundStyle(.secondary)

                        if let format = openAttempt.format {
                            Text(format.displayName)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                        }

                        if item.type == .series, case let .seasonEpisode(season, episode)? = openAttempt.progress {
                            Text(watchedUpToText(season: season, episode: episode, entry: item.watchedUpTo))
                                .font(.callout.weight(.medium))
                        } else if let progress = openAttempt.progress {
                            Text(progress.displayString)
                                .font(.callout.weight(.medium))
                        } else if item.type.supportsProgress {
                            Text("No progress logged")
                                .font(.callout)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    HStack(spacing: 10) {
                        if openAttempt.paused {
                            Button {
                                model.resumeAttempt(for: stored)
                            } label: {
                                Label("Resume", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            Button {
                                model.pauseAttempt(for: stored)
                            } label: {
                                Label("Pause", systemImage: "pause.fill")
                            }
                            .buttonStyle(.bordered)
                        }

                        if item.type == .series {
                            logEpisodeButton(item: item, stored: stored)
                        } else if item.type.supportsProgress {
                            Button {
                                showingProgressPopover = true
                            } label: {
                                Label("Log Progress", systemImage: "chart.line.uptrend.xyaxis")
                            }
                            .buttonStyle(.bordered)
                            .popover(isPresented: $showingProgressPopover) {
                                ProgressEditorPopover(item: item, openAttempt: openAttempt) { progress in
                                    model.logProgress(progress, for: stored)
                                }
                            }
                        }

                        if item.type == .series {
                            Button {
                                showingSeasonPopover = true
                            } label: {
                                Label("Finish Season", systemImage: "checkmark.rectangle")
                            }
                            .buttonStyle(.bordered)
                            .popover(isPresented: $showingSeasonPopover) {
                                SeasonFinishPopover(openAttempt: openAttempt) { season, date in
                                    model.addSeasonFinish(season: season, on: date, for: stored)
                                }
                            }
                        }

                        Button {
                            showingFinishPopover = true
                        } label: {
                            Label("Finish", systemImage: "checkmark.circle")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(!item.canFinish)
                        .popover(isPresented: $showingFinishPopover) {
                            DateConfirmPopover(
                                title: "Finish \(item.type.displayName.lowercased())",
                                message: nil,
                                confirmTitle: "Finish",
                                isDestructive: false
                            ) { date in
                                model.finishAttempt(for: stored, on: date)
                            }
                        }

                        Button {
                            showingDropPopover = true
                        } label: {
                            Label("Drop", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .popover(isPresented: $showingDropPopover) {
                            DateConfirmPopover(
                                title: "Drop \(item.type.displayName.lowercased())",
                                message: "Any progress reached will be kept on the attempt.",
                                confirmTitle: "Drop",
                                isDestructive: true
                            ) { date in
                                model.dropAttempt(for: stored, on: date)
                            }
                        }
                    }

                    if item.type == .series, !item.currentEpisodeEntries.isEmpty {
                        episodeEntriesList(item: item, stored: stored)
                    }

                    if !item.canFinish {
                        Label(
                            "Ongoing \(item.type == .series ? "series" : "podcasts") cannot be finished — only dropped. Enable Bounded run below if this work has a known end.",
                            systemImage: "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else if !item.type.supportsProgress {
                        Text("\(item.type.displayName)s do not track numeric progress.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(12)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func logEpisodeButton(item: Item, stored: StoredItem) -> some View {
        Button {
            showingProgressPopover = true
        } label: {
            Label("Log Progress", systemImage: "chart.line.uptrend.xyaxis")
        }
        .buttonStyle(.bordered)
        .popover(isPresented: $showingProgressPopover) {
            EpisodeLogPopover(item: item) { season, episode, date in
                model.logEpisode(season: season, episode: episode, on: date, for: stored)
            }
        }
    }

    private func watchedUpToText(season: Int, episode: Int, entry: EpisodeEntry?) -> String {
        let position = "Watched up to S\(season) E\(episode)"
        guard let entry else { return position }
        return "\(position), \(entry.date.shortDisplay)"
    }

    /// The current attempt's episode entries, newest first, each with a delete action.
    private func episodeEntriesList(item: Item, stored: StoredItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Episodes")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(item.currentEpisodeEntries, id: \.self) { entry in
                HStack(spacing: 8) {
                    Text("S\(entry.season) E\(entry.episode)")
                        .font(.callout.monospacedDigit())
                        .frame(width: 64, alignment: .leading)
                    Text(entry.date.shortDisplay)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        model.deleteEpisodeEntry(entry, for: stored)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Delete this entry")
                }
            }
        }
    }

    @ViewBuilder
    private func deadlineSection(stored: StoredItem) -> some View {
        let item = stored.item
        let pace = model.snapshot.config.pace
        let today = CalendarDate.today()

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Deadline")
                    .font(.headline)

                Spacer()

                if item.deadline != nil {
                    Button("Edit") {
                        showingDeadlinePopover = true
                    }
                    .buttonStyle(.bordered)
                    .popover(isPresented: $showingDeadlinePopover) {
                        DeadlineEditorPopover(existing: item.deadline) { newDate, note in
                            model.setDeadline(date: newDate, note: note, for: stored)
                        }
                    }

                    Button("Clear", role: .destructive) {
                        model.clearDeadline(for: stored)
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        showingDeadlinePopover = true
                    } label: {
                        Label("Set Deadline", systemImage: "calendar.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .popover(isPresented: $showingDeadlinePopover) {
                        DeadlineEditorPopover(existing: nil) { newDate, note in
                            model.setDeadline(date: newDate, note: note, for: stored)
                        }
                    }
                }
            }

            if let deadline = item.deadline {
                let isMissed = deadline.date < today && item.status != .done && item.status != .dropped
                let startBy = DeadlineEngine.startByDate(for: item, pace: pace)
                let daysNeeded = DeadlineEngine.daysRequired(for: item, pace: pace)
                let behind = DeadlineEngine.behindStatus(for: item, pace: pace, today: today)
                let capsuleTitle = deadlineCapsuleTitle(isMissed: isMissed, state: behind.state)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Finish by \(deadline.date.isoString)")
                            .font(.callout.weight(.medium))

                        if let note = deadline.note, !note.isEmpty {
                            Text("(\(note))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }

                        if let capsuleTitle {
                            StatusCapsule(title: capsuleTitle)
                        }
                    }

                    if let startBy {
                        Text("Start-by date: \(startBy.isoString) (\(daysNeeded) \(daysNeeded == 1 ? "day" : "days") at your pace + \(DeadlineEngine.slackDays) days' slack)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let prompt = behind.prompt {
                        Divider()
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text(prompt.explanation)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Add Session") {
                                showingAddSessionPopover = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.sessions.selectedCalendar == nil)
                            .popover(isPresented: $showingAddSessionPopover) {
                                SessionEditorPopover(model: model, item: item, mode: .add)
                            }
                            Button("Push Deadline…") {
                                showingPushDeadlinePopover = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .popover(isPresented: $showingPushDeadlinePopover) {
                                PushDeadlinePopover(
                                    model: model,
                                    item: item,
                                    pushTo: behind.pushToDate,
                                    title: prompt.pushTitle,
                                    message: prompt.pushReason
                                ) { needs in
                                    // Booked sessions stay where they are; setDeadline keeps the note and
                                    // reschedules the deadline reminder from the new start-by date, as in v1.
                                    model.setDeadline(date: behind.pushToDate, note: deadline.note, for: stored)
                                    if let needs, needs.more > 0 {
                                        pushedNeeds = PushedNeeds(itemID: item.id, more: needs.more)
                                    }
                                }
                            }
                        }
                        .padding(.top, 2)
                    }

                    if let pushed = pushedNeeds, pushed.itemID == item.id {
                        Divider()
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.caption)
                            Text("Deadline moved. You need about \(pushed.more) more \(pushed.more == 1 ? "session" : "sessions").")
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Add \(pushed.more) \(pushed.more == 1 ? "Session" : "Sessions")") {
                                Task {
                                    try? await model.sessions.addSessions(
                                        count: pushed.more,
                                        for: item,
                                        lengthMinutes: model.snapshot.config.sessions.defaultLengthMinutes,
                                        usualTimeFallback: model.sessions.usualTimeFallback(in: model.snapshot.config)
                                    )
                                    pushedNeeds = nil
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.sessions.selectedCalendar == nil)
                            Button("Done") { pushedNeeds = nil }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("No deadline set.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One capsule beside the finish date. A deadline already before today is "missed".
    /// The projected finish is today or later, so the engine also says will miss, and the
    /// two capsules would say the same thing. Behind and will miss stay for a deadline
    /// that is still today or later. The orange line and Push Deadline… are separate.
    private func deadlineCapsuleTitle(isMissed: Bool, state: BehindStatus.State) -> String? {
        if isMissed {
            return "missed"
        }
        switch state {
        case .none:
            return nil
        case .behind:
            return "behind"
        case .willMiss:
            return "will miss"
        }
    }

    @ViewBuilder
    private func metadataSection(stored: StoredItem) -> some View {
        let item = stored.item
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Metadata")
                    .font(.headline)

                Spacer()

                if !item.hasMatch {
                    Button {
                        model.openLookUpAgain(for: stored)
                    } label: {
                        Label("Look up again", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                }
            }

            SummaryGenresView(item: item) { summary, genres in
                model.setSummary(summary, genres: genres, for: stored)
            }
            .id(item.id)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                metadataRow("Type", item.type.displayName)
                if let creator = item.creator, !creator.isEmpty {
                    metadataRow("Creator", creator)
                }
                if let year = item.year {
                    metadataRow("Year", String(year))
                }
                if let length = item.length {
                    metadataRow("Length", length.displayString)
                }
                metadataRow("Added", item.added.isoString)
                if let refreshed = item.refreshed {
                    metadataRow("Refreshed", refreshed.isoString)
                }
                if let reason = item.reasonAdded, !reason.isEmpty {
                    metadataRow("Reason added", reason)
                }
                if !item.tags.isEmpty {
                    GridRow {
                        Text("Tags")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(item.tags, id: \.self) { tag in
                                Text(tag)
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }
                }
                if let link = item.link {
                    GridRow {
                        Text("Link")
                            .foregroundStyle(.secondary)
                        Link(link.absoluteString, destination: link)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                if !item.ids.isEmpty {
                    GridRow {
                        Text("External IDs")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(item.ids.keys.sorted(), id: \.self) { key in
                                Text("\(key): \(item.ids[key] ?? "")")
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                if item.type.supportsBoundedRun {
                    GridRow {
                        Text("Bounded run")
                            .foregroundStyle(.secondary)
                        Toggle(
                            "Has a known end (can be finished)",
                            isOn: Binding(
                                get: { item.boundedRun == true },
                                set: { model.setBoundedRun($0, for: stored) }
                            )
                        )
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private func metadataRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func attemptsSection(item: Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Attempts")
                    .font(.headline)
                if !item.attempts.isEmpty {
                    Text("(\(item.attempts.count))")
                        .foregroundStyle(.secondary)
                }
            }

            if item.attempts.isEmpty {
                Text("No attempts yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(item.attempts.enumerated().reversed()), id: \.offset) { index, attempt in
                        AttemptHistoryRow(attemptNumber: index + 1, attempt: attempt)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func notesSection(stored: StoredItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Notes")
                    .font(.headline)

                Spacer()

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([stored.url])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .buttonStyle(.bordered)

                Button {
                    NSWorkspace.shared.open(stored.url)
                } label: {
                    Label("Open in editor", systemImage: "square.and.pencil")
                }
                .buttonStyle(.bordered)
            }

            let trimmed = stored.document.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                Text("No notes yet. Click \"Open in editor\" to add Markdown notes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                MarkdownNotesView(markdown: stored.document.body)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func deadlineSummaryText(_ deadline: Deadline, for item: Item) -> String {
        var parts = ["Deadline: \(deadline.date.isoString)"]
        if let note = deadline.note, !note.isEmpty {
            parts.append("(\(note))")
        }
        if let startBy = DeadlineEngine.startByDate(for: item, pace: model.snapshot.config.pace) {
            parts.append("· Start by \(startBy.isoString)")
        }
        return parts.joined(separator: " ")
    }
}

/// The item's summary and genres, with an Edit button that swaps them for text fields in place.
private struct SummaryGenresView: View {
    let item: Item
    let onSave: (String, [String]) -> Void

    @State private var isEditing = false
    @State private var summaryText = ""
    @State private var genres: [String] = []
    @State private var newGenresText = ""

    var body: some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 8) {
                Text("Summary")
                    .foregroundStyle(.secondary)
                TextEditor(text: $summaryText)
                    .font(.callout)
                    .frame(minHeight: 90, maxHeight: 180)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                Text("Genres")
                    .foregroundStyle(.secondary)
                ForEach(genres, id: \.self) { genre in
                    HStack(spacing: 6) {
                        Text(genre)
                        Button {
                            genres.removeAll { $0 == genre }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(genre)")
                        .accessibilityLabel("Remove \(genre)")
                    }
                }
                TextField("Add genres, separated by commas", text: $newGenresText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addNewGenres)
                HStack {
                    Spacer()
                    Button("Cancel") { isEditing = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        addNewGenres()
                        onSave(summaryText, genres)
                        isEditing = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .font(.callout)
        } else {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    if let summary = item.summary {
                        Text(summary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("No summary.")
                            .foregroundStyle(.secondary)
                    }
                    if !item.genres.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(item.genres, id: \.self) { genre in
                                Text(genre)
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("Edit") {
                    summaryText = item.summary ?? ""
                    genres = item.genres
                    newGenresText = ""
                    isEditing = true
                }
                .buttonStyle(.bordered)
                .help("Edit the summary and genres")
            }
            .font(.callout)
        }
    }

    /// Splits only what was typed. Saved genres are never split, since one may contain a comma.
    private func addNewGenres() {
        for name in newGenresText.split(separator: ",") {
            let genre = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !genre.isEmpty, !genres.contains(where: { $0.caseInsensitiveCompare(genre) == .orderedSame }) else { continue }
            genres.append(genre)
        }
        newGenresText = ""
    }
}

private struct DeadlineEditorPopover: View {
    @Environment(\.dismiss) private var dismiss

    let existing: Deadline?
    let onSave: (CalendarDate, String?) -> Void

    @State private var chosenDate: Date
    @State private var noteText: String

    init(existing: Deadline?, onSave: @escaping (CalendarDate, String?) -> Void) {
        self.existing = existing
        self.onSave = onSave
        let initialDate = existing?.date.date()
            ?? Calendar.current.date(byAdding: .day, value: 14, to: Date())
            ?? Date()
        _chosenDate = State(initialValue: initialDate)
        _noteText = State(initialValue: existing?.note ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing == nil ? "Set deadline" : "Edit deadline")
                .font(.headline)

            DatePicker("Finish by", selection: $chosenDate, displayedComponents: .date)
                .datePickerStyle(.compact)

            TextField("Note (optional, e.g. book club)", text: $noteText)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    onSave(CalendarDate(date: chosenDate), noteText)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 280)
    }
}

struct StatusCapsule: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange.opacity(0.16), in: Capsule())
    }
}

struct PushedNeeds: Equatable {
    var itemID: UUID
    var more: Int
}

/// Push Deadline… (spec-v2 §4): the new date, why, the sessions-needed sentence, and
/// Cancel, Push Only and Push & Add N. Booked sessions stay where they are.
struct PushDeadlinePopover: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    let item: Item
    let pushTo: CalendarDate
    let title: String
    let message: String
    /// Called after the push with the sessions needed for the new date, when Cairn could count them.
    let onPush: (SessionsNeeded?) -> Void

    @State private var needs: SessionsNeeded?
    @State private var isAdding = false

    private var settings: SessionSettings { model.snapshot.config.sessions }
    private var amount: Int { SessionNeeds.amountPerSession(for: item, settings: settings) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let needs {
                Text(needs.sentence(amount: amount, unit: SessionNeeds.unitName(for: item, amount: amount)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Push Only") {
                    onPush(needs)
                    dismiss()
                }
                if let needs, needs.more > 0, model.sessions.selectedCalendar != nil {
                    Button("Push & Add \(needs.more)") {
                        Task { await pushAndAdd(needs.more) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isAdding)
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        .task {
            needs = await model.sessions.sessionsNeeded(for: item, settings: settings, before: pushTo)
        }
    }

    private func pushAndAdd(_ count: Int) async {
        isAdding = true
        defer { isAdding = false }
        onPush(nil)
        try? await model.sessions.addSessions(
            count: count,
            for: item,
            lengthMinutes: settings.defaultLengthMinutes,
            usualTimeFallback: model.sessions.usualTimeFallback(in: model.snapshot.config)
        )
        dismiss()
    }
}

private struct RatingRow: View {
    let rating: Rating?
    let onRate: (Int) -> Void

    var body: some View {
        let stars = rating?.fiveStarValue ?? 0
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { index in
                Button {
                    onRate(index)
                } label: {
                    Image(systemName: index <= stars ? "star.fill" : "star")
                        .foregroundStyle(index <= stars ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(index == 1 ? "Rate 1 star" : "Rate \(index) stars")
            }
        }
        .font(.callout)
        .help(rating?.originalDescription ?? "Rate 1 to 5 stars")
    }
}

private struct AttemptHistoryRow: View {
    let attemptNumber: Int
    let attempt: Attempt

    private var stateLabel: String {
        switch attempt.outcome {
        case .finished: "Finished"
        case .dropped: "Dropped"
        case .none: attempt.paused ? "Paused" : "In progress"
        }
    }

    private var stateColor: Color {
        switch attempt.outcome {
        case .finished: .green
        case .dropped: .red
        case .none: attempt.paused ? .orange : .blue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Attempt #\(attemptNumber)")
                    .font(.subheadline.weight(.semibold))

                Text(stateLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(stateColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(stateColor.opacity(0.14), in: Capsule())

                if let format = attempt.format {
                    Text(format.displayName)
                        .font(.caption)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }

                if let progress = attempt.progress {
                    Text(progress.displayString)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text("Origin: \(attempt.origin.displayName)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 16) {
                Text("Start: \(attempt.start.displayWithPrecision)")
                if let end = attempt.end {
                    Text("End: \(end.displayWithPrecision)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !attempt.seasons.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(attempt.seasons, id: \.season) { seasonFinish in
                        Text("Season \(seasonFinish.season) finished · \(seasonFinish.end.displayWithPrecision)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct MarkdownNotesView: View {
    let markdown: String

    private var paragraphs: [String] {
        markdown
            .trimmingCharacters(in: .newlines)
            .components(separatedBy: "\n\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, block in
                if let attributed = try? AttributedString(
                    markdown: block,
                    options: AttributedString.MarkdownParsingOptions(
                        interpretedSyntax: .inlineOnlyPreservingWhitespace
                    )
                ) {
                    Text(attributed)
                        .textSelection(.enabled)
                } else {
                    Text(block)
                        .textSelection(.enabled)
                }
            }
        }
    }
}
