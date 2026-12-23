import SwiftUI
import CairnLibrary
import CairnModel

struct ProgressEditorPopover: View {
    enum BookMode: String, CaseIterable, Identifiable {
        case page = "Page"
        case percent = "Percent"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss

    let item: Item
    let openAttempt: Attempt
    let onSave: (AttemptProgress) -> Void

    @State private var bookMode: BookMode = .page
    @State private var primaryValueText = ""
    @State private var secondaryValueText = ""

    init(item: Item, openAttempt: Attempt, onSave: @escaping (AttemptProgress) -> Void) {
        self.item = item
        self.openAttempt = openAttempt
        self.onSave = onSave

        switch openAttempt.progress {
        case .page(let p):
            _bookMode = State(initialValue: .page)
            _primaryValueText = State(initialValue: String(p))
        case .percent(let pct):
            _bookMode = State(initialValue: .percent)
            let formatted = pct == pct.rounded() ? String(Int(pct)) : String(pct)
            _primaryValueText = State(initialValue: formatted)
        case .minutes(let m):
            _primaryValueText = State(initialValue: String(m))
        case let .seasonEpisode(season, episode):
            _primaryValueText = State(initialValue: String(season))
            _secondaryValueText = State(initialValue: String(episode))
        case .episodes(let count):
            _primaryValueText = State(initialValue: String(count))
        case .lessons(let count):
            _primaryValueText = State(initialValue: String(count))
        case .none:
            if item.type == .book, openAttempt.format == .ebook {
                _bookMode = State(initialValue: .percent)
            } else if item.type == .series {
                _primaryValueText = State(initialValue: "1")
                _secondaryValueText = State(initialValue: "1")
            }
        }
    }

    private var parsedProgress: AttemptProgress? {
        let pTrim = primaryValueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sTrim = secondaryValueText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch item.type {
        case .book:
            if openAttempt.format == .audiobook {
                guard let m = Int(pTrim), m >= 0 else { return nil }
                return .minutes(m)
            }
            switch bookMode {
            case .page:
                guard let p = Int(pTrim), p >= 0 else { return nil }
                return .page(p)
            case .percent:
                guard let pct = Double(pTrim), pct >= 0, pct <= 100 else { return nil }
                return .percent(pct)
            }
        case .series:
            guard let s = Int(pTrim), s >= 1, let e = Int(sTrim), e >= 1 else { return nil }
            return .seasonEpisode(season: s, episode: e)
        case .podcast:
            guard let ep = Int(pTrim), ep >= 0 else { return nil }
            return .episodes(ep)
        case .course:
            guard let l = Int(pTrim), l >= 0 else { return nil }
            return .lessons(l)
        case .film, .album:
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Log progress")
                .font(.headline)

            if item.type == .book {
                if openAttempt.format == .audiobook {
                    TextField("Minutes listened", text: $primaryValueText)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Picker("Unit", selection: $bookMode) {
                        ForEach(BookMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField(bookMode == .page ? "Page number" : "Percent (0–100)", text: $primaryValueText)
                        .textFieldStyle(.roundedBorder)
                }
            } else if item.type == .series {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Season")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Season", text: $primaryValueText)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Episode")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Episode", text: $secondaryValueText)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            } else if item.type == .podcast {
                TextField("Episodes", text: $primaryValueText)
                    .textFieldStyle(.roundedBorder)
            } else if item.type == .course {
                TextField("Lessons", text: $primaryValueText)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    if let progress = parsedProgress {
                        onSave(progress)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(parsedProgress == nil)
            }
        }
        .padding(14)
        .frame(width: 250)
    }
}

struct DateConfirmPopover: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let message: String?
    let confirmTitle: String
    let isDestructive: Bool
    let onConfirm: (CalendarDate) -> Void

    @State private var chosenDate = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DatePicker("Date", selection: $chosenDate, displayedComponents: .date)
                .datePickerStyle(.compact)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                if isDestructive {
                    Button(confirmTitle, role: .destructive) {
                        onConfirm(CalendarDate(date: chosenDate))
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button(confirmTitle) {
                        onConfirm(CalendarDate(date: chosenDate))
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}

struct SeasonFinishPopover: View {
    @Environment(\.dismiss) private var dismiss

    let openAttempt: Attempt
    let onSave: (Int, CalendarDate) -> Void

    @State private var seasonText: String
    @State private var chosenDate = Date()

    init(openAttempt: Attempt, onSave: @escaping (Int, CalendarDate) -> Void) {
        self.openAttempt = openAttempt
        self.onSave = onSave

        let suggestedSeason: Int
        if case let .seasonEpisode(season, _) = openAttempt.progress {
            suggestedSeason = season
        } else if let maxSeason = openAttempt.seasons.map(\.season).max() {
            suggestedSeason = maxSeason + 1
        } else {
            suggestedSeason = 1
        }
        _seasonText = State(initialValue: String(suggestedSeason))
    }

    private var parsedSeason: Int? {
        guard let s = Int(seasonText.trimmingCharacters(in: .whitespacesAndNewlines)), s >= 1 else {
            return nil
        }
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record season finish")
                .font(.headline)

            TextField("Season number", text: $seasonText)
                .textFieldStyle(.roundedBorder)

            DatePicker("Finished on", selection: $chosenDate, displayedComponents: .date)
                .datePickerStyle(.compact)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Record") {
                    if let season = parsedSeason {
                        onSave(season, CalendarDate(date: chosenDate))
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(parsedSeason == nil)
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}

/// Log Progress for a series: one finished episode with the day it was watched (issue #63).
struct EpisodeLogPopover: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (Int, Int, CalendarDate) -> Void

    @State private var seasonText: String
    @State private var episodeText: String
    @State private var chosenDate = Date()

    init(item: Item, onSave: @escaping (Int, Int, CalendarDate) -> Void) {
        self.onSave = onSave
        let next = item.nextEpisode()
        _seasonText = State(initialValue: String(next.season))
        _episodeText = State(initialValue: String(next.episode))
    }

    private var parsed: (season: Int, episode: Int)? {
        guard let s = Int(seasonText.trimmingCharacters(in: .whitespacesAndNewlines)), s >= 1,
              let e = Int(episodeText.trimmingCharacters(in: .whitespacesAndNewlines)), e >= 1 else {
            return nil
        }
        return (s, e)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Log episode")
                .font(.headline)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Season")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Season", text: $seasonText)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Episode")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Episode", text: $episodeText)
                        .textFieldStyle(.roundedBorder)
                }
            }

            DatePicker("Watched on", selection: $chosenDate, displayedComponents: .date)
                .datePickerStyle(.compact)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    if let parsed {
                        onSave(parsed.season, parsed.episode, CalendarDate(date: chosenDate))
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(parsed == nil)
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}

/// Starts an item: a format menu for a book, a plain button for anything else.
struct StartAttemptControl: View {
    let model: AppModel
    let stored: StoredItem

    var body: some View {
        if stored.item.type == .book {
            Menu("Start") {
                ForEach(AttemptFormat.standardBookFormats, id: \.self) { format in
                    Button(format.displayName) {
                        model.startAttempt(for: stored, format: format)
                    }
                }
            }
        } else {
            Button("Start") {
                model.startAttempt(for: stored)
            }
        }
    }
}
