import AppKit
import SwiftUI
import CairnModel
import CairnLibrary
import CairnQueue
import CairnMetadata

struct SearchAddSheet: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    let mode: AddSheetMode

    @State private var query: String
    @State private var candidates: [MatchCandidate] = []
    @State private var linkResolution: LinkResolution?
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchError: String?
    @State private var showingHandEntry = false
    @State private var isApplyingSelection = false
    /// Limits title searches to one type; nil searches every source.
    @State private var categoryFilter: ItemType?

    // Add-step options
    @State private var addMode: AddModeChoice = .queue
    @State private var queuePlacement: QueuePlacement = .bottom
    @State private var bookFormat: AttemptFormat = .paper
    @State private var finishedDate = Date()

    // Course Open Graph prefill fields (for `.unknownLink`)
    @State private var courseTitle = ""
    @State private var courseLessonsText = ""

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
        case .sharedURL(let url):
            _query = State(initialValue: url.absoluteString)
        }
    }

    private var existingItem: StoredItem? {
        if case .lookUpAgain(let stored) = mode { return stored }
        return nil
    }

    private var isSharedURLMode: Bool {
        if case .sharedURL = mode { return true }
        return false
    }

    private var isSendToDeepwell: Bool {
        if case .sendToDeepwell = linkResolution { return true }
        return false
    }

    private var sheetTitle: String {
        switch mode {
        case .add: "Add Item"
        case .lookUpAgain(let stored): "Look up “\(stored.item.title)”"
        case .sharedURL: "Shared from Safari"
        }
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

    private var showBookFormatPicker: Bool {
        guard addMode != .queue else { return false }
        if case .unknownLink = linkResolution { return false }
        return !showingHandEntry || handType == .book
    }

    private var showAddOptionsBar: Bool {
        guard existingItem == nil else { return false }
        if case .sendToDeepwell = linkResolution { return false }
        return true
    }

    private var selectedAddAction: AddAction {
        switch addMode {
        case .queue:
            .queue(queuePlacement)
        case .startedToday:
            .startedToday(format: showBookFormatPicker ? bookFormat : nil)
        case .finishedOn:
            .finishedOn(date: CalendarDate(date: finishedDate), format: showBookFormatPicker ? bookFormat : nil)
        }
    }

    private var handSubmitTitle: String {
        switch addMode {
        case .queue: "Add to Queue"
        case .startedToday: "Add & Start"
        case .finishedOn: "Add as Finished"
        }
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
                        clearQueryState()
                        query = ""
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

            if existingItem == nil && !showingHandEntry {
                Picker("Search in", selection: $categoryFilter) {
                    Text("All").tag(ItemType?.none)
                    ForEach(Self.searchableTypes, id: \.self) { itemType in
                        Text(itemType.pluralName).tag(ItemType?.some(itemType))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Search only one category")
            }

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

            if showAddOptionsBar {
                AddOptionsBar(
                    addMode: $addMode,
                    queuePlacement: $queuePlacement,
                    bookFormat: $bookFormat,
                    finishedDate: $finishedDate,
                    showBookFormatPicker: showBookFormatPicker,
                    formatLabel: showingHandEntry ? "Format" : "Book format"
                )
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

                Button(isSendToDeepwell ? "Done" : "Cancel") {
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
        .frame(width: 560, height: showingHandEntry ? 470 : 575)
        .onAppear {
            searchFocused = !isSharedURLMode
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                triggerSearch(immediate: true)
            }
        }
        .onChange(of: query) { _, newValue in
            if showingHandEntry { return }
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                clearQueryState()
            } else {
                triggerSearch(immediate: false)
            }
        }
        .onChange(of: categoryFilter) { _, newValue in
            if let newValue { handType = newValue }
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                candidates = []
                triggerSearch(immediate: true)
            }
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    /// Types that have a metadata source to search (courses are added by link or by hand).
    private static let searchableTypes: [ItemType] = [.book, .film, .series, .album, .podcast]

    @ViewBuilder
    private var resultsSection: some View {
        switch linkResolution {
        case .sendToDeepwell(let url, let title, let imageURL, let siteName):
            SendToDeepwellView(
                url: url,
                title: title,
                imageURL: imageURL,
                siteName: siteName,
                coverCache: model.coverCache
            )

        case .unknownLink(let url, _, let imageURL, let description):
            UnknownLinkView(
                url: url,
                imageURL: imageURL,
                description: description,
                coverCache: model.coverCache,
                courseTitle: $courseTitle,
                lessonsText: $courseLessonsText,
                submitTitle: "Add as course",
                isSubmitting: isApplyingSelection
            ) { resolvedTitle, lessonsCount in
                addAsCourse(url: url, title: resolvedTitle, imageURL: imageURL, lessonsCount: lessonsCount)
            }

        case .directWork, .candidates, .none:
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

    private func clearQueryState() {
        searchTask?.cancel()
        candidates = []
        linkResolution = nil
        courseTitle = ""
        courseLessonsText = ""
        hasSearched = false
        searchError = nil
        isSearching = false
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
                linkResolution = nil
            }

            if let url = LinkResolver.parseHTTPURL(from: currentQuery) {
                do {
                    let resolution = try await model.resolveLink(url)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        isSearching = false
                        hasSearched = true
                        handleLinkResolution(resolution)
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
                return
            }

            let typeFilter: ItemType? = existingItem.map { stored in
                switch stored.item.type {
                case .book, .film, .series, .album, .podcast: stored.item.type
                case .course: nil
                }
            } ?? categoryFilter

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

    @MainActor
    private func handleLinkResolution(_ resolution: LinkResolution) {
        switch resolution {
        case .directWork(let candidate):
            if isSharedURLMode {
                candidates = [candidate]
            } else {
                selectCandidate(candidate)
            }
        case .candidates(let list):
            candidates = list
        case .sendToDeepwell:
            candidates = []
            if existingItem == nil {
                linkResolution = resolution
            }
        case .unknownLink(_, let title, _, _):
            candidates = []
            if existingItem == nil {
                courseTitle = title ?? ""
                courseLessonsText = ""
                linkResolution = resolution
            }
        }
    }

    private func selectCandidate(_ candidate: MatchCandidate) {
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

    private func addAsCourse(url: URL, title: String, imageURL: URL?, lessonsCount: Int?) {
        guard !isApplyingSelection else { return }
        isApplyingSelection = true
        searchTask?.cancel()
        Task {
            await model.addCourse(
                url: url,
                title: title,
                imageURL: imageURL,
                lessonsCount: lessonsCount,
                action: selectedAddAction
            )
            await MainActor.run {
                isApplyingSelection = false
                dismiss()
            }
        }
    }
}
