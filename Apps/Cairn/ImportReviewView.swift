import AppKit
import SwiftUI
import CairnModel
import CairnMetadata
import CairnImport

struct ImportReviewView: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    @State private var selectedURL: URL
    @State private var searchingRow: ReviewRow?
    @State private var handEntryRow: ReviewRow?
    @State private var resolvingRowKey: String?

    init(model: AppModel, initialURL: URL) {
        self.model = model
        _selectedURL = State(initialValue: initialURL)
    }

    private var availableLists: [(url: URL, list: ReviewList)] {
        model.pendingReviewLists
    }

    private var currentList: ReviewList? {
        availableLists.first(where: { $0.url == selectedURL })?.list
            ?? availableLists.first?.list
    }

    private var currentURL: URL {
        if availableLists.contains(where: { $0.url == selectedURL }) {
            return selectedURL
        }
        return availableLists.first?.url ?? selectedURL
    }

    private var pendingRows: [ReviewRow] {
        currentList?.pendingRows ?? []
    }

    private var isIMDb: Bool {
        (currentList?.service ?? model.reviewService(for: currentURL)) == IMDbImporter.serviceName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()

            if pendingRows.isEmpty {
                ContentUnavailableView {
                    Label("Review list complete", systemImage: "checkmark.circle")
                } description: {
                    Text("Every row in this import review list has been matched, entered by hand, or skipped.")
                } actions: {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(pendingRows) { row in
                            ReviewRowCard(
                                row: row,
                                isIMDb: isIMDb,
                                coverCache: model.coverCache,
                                isBusy: resolvingRowKey == row.rowKey,
                                onPickCandidate: { candidate in
                                    pickCandidate(candidate, for: row)
                                },
                                onSearch: {
                                    searchingRow = row
                                },
                                onEnterByHand: {
                                    handEntryRow = row
                                },
                                onSkip: {
                                    model.skipReviewRow(row, in: currentURL)
                                }
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Divider()

            HStack {
                Text("Saved in \(currentURL.lastPathComponent)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 560)
        .sheet(item: $searchingRow) { row in
            ReviewSearchMatchSheet(model: model, row: row, reviewListURL: currentURL, isIMDb: isIMDb) { candidate in
                pickCandidate(candidate, for: row)
            }
        }
        .sheet(item: $handEntryRow) { row in
            ReviewHandEntrySheet(row: row, isIMDb: isIMDb) { type, title, creator, year, length in
                model.resolveReviewRowByHand(
                    row,
                    type: type,
                    title: title,
                    creator: creator,
                    year: year,
                    length: length,
                    in: currentURL
                )
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Import Review List")
                    .font(.title2.weight(.semibold))
                Text(pendingRows.isEmpty
                     ? "No pending rows remaining"
                     : "\(pendingRows.count) \(pendingRows.count == 1 ? "row" : "rows") waiting to be matched, entered by hand, or skipped")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if availableLists.count > 1 {
                Picker("Review list", selection: $selectedURL) {
                    ForEach(availableLists, id: \.url) { entry in
                        Text(entry.url.lastPathComponent).tag(entry.url)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 230)
            }
        }
    }

    private func pickCandidate(_ candidate: LookupCandidate, for row: ReviewRow) {
        guard resolvingRowKey == nil else { return }
        resolvingRowKey = row.rowKey
        let targetURL = currentURL
        Task {
            await model.resolveReviewRowWithMatch(row, candidate: candidate, in: targetURL)
            await MainActor.run {
                resolvingRowKey = nil
            }
        }
    }
}

private struct ReviewRowCard: View {
    let row: ReviewRow
    let isIMDb: Bool
    let coverCache: CoverCache
    let isBusy: Bool
    let onPickCandidate: (LookupCandidate) -> Void
    let onSearch: () -> Void
    let onEnterByHand: () -> Void
    let onSkip: () -> Void

    private var shelfLabel: String? {
        let key = isIMDb ? "Title Type" : "Exclusive Shelf"
        let shelf = CSVRow(fields: row.rawFields)[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return shelf?.isEmpty == true ? nil : shelf
    }

    private var idLabel: String? {
        if isIMDb {
            return row.rowKey
        }
        return GoodreadsImporter.stripISBNFormula(row.rawFields["ISBN13"]).map { "ISBN \($0)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title)
                        .font(.headline)

                    HStack(spacing: 8) {
                        if let creator = row.creator, !creator.isEmpty {
                            Text(creator)
                                .foregroundStyle(.secondary)
                        }
                        if let year = row.year {
                            Text(String(year))
                                .foregroundStyle(.tertiary)
                        }
                        if let idLabel {
                            Text(idLabel)
                                .foregroundStyle(.tertiary)
                                .font(.caption.monospaced())
                        }
                    }
                    .font(.subheadline)
                }

                Spacer()

                if let shelfLabel {
                    Text(shelfLabel)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
            }

            if !row.candidates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Possible matches")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    ForEach(row.candidates.prefix(4)) { candidate in
                        HStack(spacing: 10) {
                            ReviewCoverThumbnail(url: candidate.coverURL, coverCache: coverCache)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.title)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    if let creator = candidate.creator, !creator.isEmpty {
                                        Text(creator)
                                            .foregroundStyle(.secondary)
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
                                .font(.caption)
                            }

                            Spacer()

                            Button("Pick a match") {
                                onPickCandidate(candidate)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(isBusy)
                        }
                        .padding(8)
                        .background(.background, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            } else {
                Text(isIMDb
                     ? "TMDB found no film or series for this IMDb id."
                     : "No automatic match found on Open Library.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Pick a match…", action: onSearch)
                    .disabled(isBusy)

                Button("Enter by hand…", action: onEnterByHand)
                    .disabled(isBusy)

                Spacer()

                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Skip", role: .destructive, action: onSkip)
                    .disabled(isBusy)
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(.quaternary, lineWidth: 1)
        )
    }
}

private struct ReviewSearchMatchSheet: View {
    @Environment(\.dismiss) private var dismiss

    let model: AppModel
    let row: ReviewRow
    let reviewListURL: URL
    let isIMDb: Bool
    let onSelect: (LookupCandidate) -> Void

    @State private var query: String
    @State private var candidates: [LookupCandidate] = []
    @State private var isSearching = false
    @State private var searchError: String?

    init(
        model: AppModel,
        row: ReviewRow,
        reviewListURL: URL,
        isIMDb: Bool,
        onSelect: @escaping (LookupCandidate) -> Void
    ) {
        self.model = model
        self.row = row
        self.reviewListURL = reviewListURL
        self.isIMDb = isIMDb
        self.onSelect = onSelect
        // TMDB matches titles best without the director's name.
        let initial = isIMDb
            ? row.title
            : [row.title, row.creator].compactMap { $0 }.joined(separator: " ")
        _query = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pick a match for “\(row.title)”")
                .font(.headline)

            HStack(spacing: 8) {
                TextField(isIMDb ? "Search TMDB for the film or series…" : "Search Open Library by title or ISBN…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        runSearch()
                    }
                Button("Search", action: runSearch)
                    .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let searchError {
                Text(searchError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if isSearching {
                ProgressView(isIMDb ? "Searching TMDB…" : "Searching Open Library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if candidates.isEmpty {
                ContentUnavailableView(
                    "No results",
                    systemImage: "magnifyingglass",
                    description: Text("Try editing the search terms or close to enter this item by hand.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(candidates) { candidate in
                    HStack(spacing: 10) {
                        ReviewCoverThumbnail(url: candidate.coverURL, coverCache: model.coverCache)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.title)
                                .font(.subheadline.weight(.medium))
                            HStack(spacing: 6) {
                                if let creator = candidate.creator, !creator.isEmpty {
                                    Text(creator)
                                        .foregroundStyle(.secondary)
                                }
                                if let year = candidate.year {
                                    Text(String(year))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .font(.caption)
                        }
                        Spacer()
                        Button("Pick") {
                            onSelect(candidate)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .listStyle(.inset)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 520, height: 420)
        .onAppear {
            runSearch()
        }
    }

    private func runSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        searchError = nil
        Task {
            do {
                let results = try await model.searchForImportReview(query: trimmed, in: reviewListURL)
                await MainActor.run {
                    candidates = results
                    isSearching = false
                }
            } catch {
                await MainActor.run {
                    searchError = error.localizedDescription
                    isSearching = false
                }
            }
        }
    }
}

private struct ReviewHandEntrySheet: View {
    @Environment(\.dismiss) private var dismiss

    let row: ReviewRow
    let isIMDb: Bool
    let onSave: (ItemType, String, String?, Int?, Int?) -> Void

    @State private var type: ItemType
    @State private var title: String
    @State private var creator: String
    @State private var yearText: String
    @State private var pagesText: String

    init(row: ReviewRow, isIMDb: Bool, onSave: @escaping (ItemType, String, String?, Int?, Int?) -> Void) {
        self.row = row
        self.isIMDb = isIMDb
        self.onSave = onSave
        _type = State(initialValue: isIMDb ? IMDbImporter.suggestedItemType(for: row) : .book)
        _title = State(initialValue: row.title)
        _creator = State(initialValue: row.creator ?? "")
        _yearText = State(initialValue: row.year.map(String.init) ?? "")
        let fields = CSVRow(fields: row.rawFields)
        let suggestedType = isIMDb ? IMDbImporter.suggestedItemType(for: row) : .book
        // IMDb's runtime is an episode's length for a series, so only a film's is a useful default.
        let length = isIMDb
            ? (suggestedType == .film ? fields["Runtime (mins)"] : nil)
            : fields["Number of Pages"]
        _pagesText = State(initialValue: length?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
    }

    private var canSave: Bool {
        let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let yTrim = yearText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pTrim = pagesText.trimmingCharacters(in: .whitespacesAndNewlines)
        return hasTitle && (yTrim.isEmpty || Int(yTrim) != nil) && (pTrim.isEmpty || Int(pTrim) != nil)
    }

    private var lengthLabel: String {
        switch type {
        case .film: "Minutes (optional)"
        case .series: "Episodes (optional)"
        default: "Pages (optional)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enter item by hand")
                .font(.headline)

            Form {
                if isIMDb {
                    Picker("Type", selection: $type) {
                        Text("Film").tag(ItemType.film)
                        Text("Series").tag(ItemType.series)
                    }
                }
                TextField("Title", text: $title)
                TextField("Creator (optional)", text: $creator)
                TextField("Year (optional)", text: $yearText)
                TextField(lengthLabel, text: $pagesText)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add Item") {
                    let y = Int(yearText.trimmingCharacters(in: .whitespacesAndNewlines))
                    let p = Int(pagesText.trimmingCharacters(in: .whitespacesAndNewlines))
                    let c = creator.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(type, title, c.isEmpty ? nil : c, y, p)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(16)
        .frame(width: 420, height: 320)
    }
}

private struct ReviewCoverThumbnail: View {
    let url: URL?
    let coverCache: CoverCache

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(.quaternary.opacity(0.6))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "book.closed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 30, height: 44)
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
