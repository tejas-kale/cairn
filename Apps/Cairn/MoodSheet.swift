import SwiftUI
import CairnLibrary
import CairnModel
import CairnQueue

/// "Pick for me": one mood in, three queued or paused items out, each with a reason.
struct MoodSheet: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel

    @State private var mood = ""
    @State private var typeFilter: ItemType?
    @State private var picks: [MoodPick] = []
    /// Items already suggested for this mood and type; Try again leaves them out.
    @State private var shownIDs: Set<UUID> = []
    @State private var isThinking = false
    @State private var message: String?
    @State private var suggestTask: Task<Void, Never>?
    @FocusState private var moodFocused: Bool

    private var trimmedMood: String {
        mood.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let unavailable = MoodSuggester.unavailableMessage
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Pick for me")
                    .font(.title2.weight(.semibold))
                Spacer()
                if isThinking {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let unavailable {
                ContentUnavailableView(
                    "Mood suggestions unavailable",
                    systemImage: "sparkles",
                    description: Text(unavailable)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Picker("Type", selection: $typeFilter) {
                    Text("Any").tag(ItemType?.none)
                    ForEach(ItemType.allCases, id: \.self) { type in
                        Text(type.pluralName).tag(ItemType?.some(type))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack {
                    TextField("How are you feeling?", text: $mood)
                        .textFieldStyle(.roundedBorder)
                        .focused($moodFocused)
                        .onSubmit(suggest)
                    Button("Suggest", action: suggest)
                        .buttonStyle(.borderedProminent)
                        .disabled(trimmedMood.isEmpty || isThinking)
                }

                results
            }

            Divider()

            HStack {
                if !picks.isEmpty || !shownIDs.isEmpty {
                    Button("Try again", action: askForPicks)
                        .disabled(isThinking || trimmedMood.isEmpty)
                        .help("Suggest different items")
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 430)
        .onAppear { moodFocused = true }
        .onChange(of: typeFilter) { reset() }
        .onDisappear { suggestTask?.cancel() }
    }

    @ViewBuilder
    private var results: some View {
        if let message {
            Text(message)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(picks) { pick in
                        if let stored = model.item(for: pick.itemID) {
                            MoodPickRow(model: model, stored: stored, reason: pick.reason) {
                                dismiss()
                                model.openSearchResult(id: stored.id)
                            }
                            if pick.id != picks.last?.id { Divider() }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isThinking ? 0.5 : 1)
        }
    }

    private func reset() {
        suggestTask?.cancel()
        isThinking = false
        picks = []
        shownIDs = []
        message = nil
    }

    /// A fresh request for the mood as typed.
    private func suggest() {
        guard !trimmedMood.isEmpty, !isThinking else { return }
        reset()
        askForPicks()
    }

    private func askForPicks() {
        guard #available(macOS 26, *) else { return }
        let pool = model.moodPool(type: typeFilter, excluding: shownIDs)
        guard !pool.isEmpty else {
            picks = []
            message = shownIDs.isEmpty
                ? "Nothing queued or paused to choose from."
                : "You've seen everything. Suggest again to start over."
            return
        }
        let mood = trimmedMood
        let candidates = MoodRanker.rank(pool, mood: mood)
        isThinking = true
        message = nil
        suggestTask = Task { @MainActor in
            do {
                let chosen = try await MoodSuggester.picks(mood: mood, candidates: candidates)
                guard !Task.isCancelled else { return }
                picks = chosen
                shownIDs.formUnion(chosen.map(\.itemID))
            } catch {
                guard !Task.isCancelled else { return }
                picks = []
                message = "Could not get suggestions: \(error.localizedDescription)"
            }
            isThinking = false
        }
    }
}

private struct MoodPickRow: View {
    let model: AppModel
    let stored: StoredItem
    let reason: String
    let onOpen: () -> Void

    private var item: Item { stored.item }

    private var byline: String {
        [item.type.displayName, item.creator, item.year.map(String.init)].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline)
                Text(byline)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(reason)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            startControl
            Button("Open", action: onOpen)
        }
        .controlSize(.small)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var startControl: some View {
        switch item.status {
        case .paused:
            Button("Resume") { model.resumeAttempt(for: stored) }
        case .queued where item.type == .book:
            Menu("Start") {
                ForEach(AttemptFormat.standardBookFormats, id: \.self) { format in
                    Button(format.displayName) { model.startAttempt(for: stored, format: format) }
                }
            }
            .fixedSize()
        case .queued:
            Button("Start") { model.startAttempt(for: stored) }
        case .inProgress, .done, .dropped:
            Text(item.status.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
