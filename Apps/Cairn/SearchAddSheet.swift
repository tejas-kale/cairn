import AppKit
import SwiftUI
import CairnModel
import CairnLibrary
import CairnQueue
import CairnMetadata

private enum AddModeChoice: String, CaseIterable, Identifiable {
    case queue = "Queue"
    case startedToday = "Started today"
    case finishedOn = "Finished on…"

    var id: Self { self }
}

struct SearchAddSheet: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    let mode: AddSheetMode

    @State private var query: String
    @State private var candidates: [LookupCandidate] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchError: String?
    @State private var showingHandEntry = false
    @State private var isApplyingSelection = false

    // Add-step options
    @State private var addMode: AddModeChoice = .queue
    @State private var queuePlacement: QueuePlacement = .bottom
    @State private var bookFormat: AttemptFormat = .paper
    @State private var finishedDate = Date()

    // Hand-entry fallback fields
    @State private var handType: ItemType = .book
    @State private var handTitle = ""
    @State private var handCreator = ""
    @State private var handYearText = ""

    @State private var searchTask: Task<Void, Never>?
    @FocusState private var searchFocused: Bool

    init(model: AppModel, mode: AddSheetMode) {
        self.model = model
        self.mode = mode
        switch mode {
        case .add:
            _query = State(initialValue: "")
        case .lookUpAgain(let stored):
            _query = State(initialValue: stored.item.title)
            _handType = State(initialValue: stored.item.type)
        }
    }

    private var existingItem: StoredItem? {
        if case .lookUpAgain(let stored) = mode { return stored }
        return nil
    }

    private var sheetTitle: String {
        if let existing = existingItem {
            return "Look up “\(existing.item.title)”"
        }
        return "Add Item"
    }

    private var parsedHandYear: Int? {
        let trimmed = handYearText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Int(trimmed)
    }

    private var canSubmitHandEntry: Bool {
        let hasTitle = !handTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let trimmedYear = handYearText.trimmingCharacters(in: .whitespacesAndNewlines)
        let validYear = trimmedYear.isEmpty || Int(trimmedYear) != nil
        return hasTitle && validYear
    }

    private var selectedAddAction: AddAction {
        switch addMode {
        case .queue:
            return .queue(queuePlacement)
        case .startedToday:
            return .startedToday(format: bookFormat)
        case .finishedOn:
            return .finishedOn(date: CalendarDate(date: finishedDate), format: bookFormat)
        }
    }

    private var handSubmitTitle: String {
        switch addMode {
        case .queue: "Add to Queue"
        case .startedToday: "Add & Start"
        case .finishedOn: "Add as Finished"
        }
    }

    private var showBookFormatPicker: Bool {
        guard addMode != .queue else { return false }
        return !showingHandEntry || handType == .book
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(sheetTitle)
                    .font(.title2.weight(.semibold))
                Spacer()
                if isSearching || isApplyingSelection {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search by title, ISBN, or link…", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit {
                        triggerSearch(immediate: true)
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                        candidates = []
                        hasSearched = false
                        searchError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            if let searchError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(searchError)
                        .font(.callout)
                    Spacer()
                }
                .padding(10)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            if existingItem == nil {
                addOptionsBar
            }

            if showingHandEntry && existingItem == nil {
                handEntrySection
            } else {
                resultsSection
            }

            Divider()

            HStack {
                if existingItem == nil {
                    Button(showingHandEntry ? "Back to search results" : "No match / Add by hand") {
                        if !showingHandEntry && handTitle.isEmpty {
                            handTitle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        showingHandEntry.toggle()
                    }
                    .buttonStyle(.link)
                }

                Spacer()

                Button("Cancel") {
                    searchTask?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if showingHandEntry && existingItem == nil {
                    Button(handSubmitTitle) {
                        model.addItemByHand(
                            type: handType,
                            title: handTitle,
                            year: parsedHandYear,
                            creator: handCreator,
                            action: selectedAddAction
                        )
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmitHandEntry)
                }
            }
        }
        .padding(20)
        .frame(width: 560, height: showingHandEntry ? 470 : 540)
        .onAppear {
            searchFocused = true
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                triggerSearch(immediate: true)
            }
        }
        .onChange(of: query) { _, newValue in
            if showingHandEntry { return }
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                searchTask?.cancel()
                candidates = []
                hasSearched = false
                searchError = nil
                isSearching = false
            } else {
                triggerSearch(immediate: false)
            }
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        if candidates.isEmpty {
            if isSearching {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Searching…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hasSearched {
                ContentUnavailableView {
                    Label("No matches found", systemImage: "magnifyingglass")
                } description: {
                    if existingItem == nil {
                        Text("Try another title or link, or add the item by hand.")
                    } else {
                        Text("Try a different title, creator, or link.")
                    }
                } actions: {
                    if existingItem == nil {
                        Button("Add by hand") {
                            handTitle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                            showingHandEntry = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Search to add an item",
                    systemImage: "magnifyingglass",
                    description: Text("Enter a title or paste an ISBN or link to look it up.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            List(candidates) { candidate in
                CandidateRow(
                    candidate: candidate,
                    coverCache: model.coverCache,
                    actionTitle: existingItem == nil ? "Add" : "Match"
                ) {
                    selectCandidate(candidate)
                }
            }
            .listStyle(.inset)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(.quaternary, lineWidth: 1)
            )
        }
    }

    private var addOptionsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Add as", selection: $addMode) {
                ForEach(AddModeChoice.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 12) {
                switch addMode {
                case .queue:
                    Text("Placement")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Picker("Placement", selection: $queuePlacement) {
                        ForEach(QueuePlacement.allCases) { placement in
                            Text(placement.displayName).tag(placement)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 220)
                    Spacer()

                case .startedToday:
                    if showBookFormatPicker {
                        Text(showingHandEntry ? "Format" : "Book format")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Picker("Format", selection: $bookFormat) {
                            ForEach(AttemptFormat.standardBookFormats, id: \.self) { format in
                                Text(format.displayName).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 250)
                    } else {
                        Text("Creates an open attempt dated today.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                case .finishedOn:
                    DatePicker("Date", selection: $finishedDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()

                    if showBookFormatPicker {
                        Picker("Format", selection: $bookFormat) {
                            ForEach(AttemptFormat.standardBookFormats, id: \.self) { format in
                                Text(format.displayName).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 230)
                    }
                    Spacer()
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private var handEntrySection: some View {
        Form {
            Picker("Type", selection: $handType) {
                ForEach(ItemType.allCases, id: \.self) { itemType in
                    Text(itemType.displayName).tag(itemType)
                }
            }
            TextField("Title", text: $handTitle)
            TextField("Creator (optional)", text: $handCreator)
            TextField("Year (optional)", text: $handYearText)
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func triggerSearch(immediate: Bool) {
        searchTask?.cancel()
        let currentQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !currentQuery.isEmpty else { return }

        searchTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled else { return }

            await MainActor.run {
                isSearching = true
                searchError = nil
            }

            let typeFilter: ItemType? = existingItem.flatMap { stored in
                switch stored.item.type {
                case .book, .film, .series, .album, .podcast: stored.item.type
                case .course: nil
                }
            }

            do {
                let result = try await model.searchMetadata(query: currentQuery, typeFilter: typeFilter)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    isSearching = false
                    hasSearched = true
                    switch result {
                    case .directMatch(let candidate):
                        selectCandidate(candidate)
                    case .candidates(let list):
                        candidates = list
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    isSearching = false
                    hasSearched = true
                    searchError = "Lookup failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func selectCandidate(_ candidate: LookupCandidate) {
        guard !isApplyingSelection else { return }
        isApplyingSelection = true
        searchTask?.cancel()
        Task {
            if let existing = existingItem {
                await model.applyMatch(candidate, to: existing)
            } else {
                await model.addCandidate(candidate, action: selectedAddAction)
            }
            await MainActor.run {
                isApplyingSelection = false
                dismiss()
            }
        }
    }
}

private struct CandidateRow: View {
    let candidate: LookupCandidate
    let coverCache: CoverCache
    let actionTitle: String
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnailView(
                url: candidate.coverURL,
                itemType: candidate.type,
                coverCache: coverCache
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .font(.headline)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if let creator = candidate.creator, !creator.isEmpty {
                        Text(creator)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let year = candidate.year {
                        Text(String(year))
                            .foregroundStyle(.tertiary)
                    }
                    if let length = candidate.length {
                        Text("\(length.value) \(length.unit.rawValue)")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.subheadline)
            }

            Spacer()

            Text(candidate.type.displayName)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())

            Button(actionTitle, action: onSelect)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onSelect)
    }
}

private struct CoverThumbnailView: View {
    let url: URL?
    let itemType: ItemType
    let coverCache: CoverCache

    @State private var image: NSImage?

    private var placeholderSystemImage: String {
        switch itemType {
        case .book: "book.closed"
        case .film: "film"
        case .series: "tv"
        case .album: "opticaldisc"
        case .podcast: "mic"
        case .course: "graduationcap"
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(.quaternary.opacity(0.6))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: placeholderSystemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 36, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: url) {
            image = nil
            guard let url else { return }
            if let data = try? await coverCache.data(for: url),
               let decoded = NSImage(data: data) {
                image = decoded
            }
        }
    }
}
