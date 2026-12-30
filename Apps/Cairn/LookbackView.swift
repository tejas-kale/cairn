import AppKit
import SwiftUI
import CairnLookback
import CairnMetadata
import CairnModel
import CairnPieces

struct LookbackView: View {
    @Bindable var model: AppModel

    @State private var filter: LookbackFilter = LookbackFilter()
    @State private var selectionState = LookbackSelectionState(selection: .day(.today()))
    @State private var showingFilterPopover = false

    private var today: CalendarDate { .today() }

    private var items: [Item] {
        model.snapshot.items.map(\.item)
    }

    private var availableYears: [Int] {
        LookbackBuilder.availableYears(from: items, pieces: model.pieces, today: today)
    }

    private var yearChoices: [LookbackYearChoice] {
        availableYears.map { .year($0) } + [.undated]
    }

    private var filteredData: LookbackFilteredData {
        LookbackBuilder.buildFiltered(from: items, pieces: model.pieces, filter: filter, today: today)
    }

    private var selectedChoiceIndex: Int? {
        yearChoices.firstIndex(of: filter.yearChoice)
    }

    private var canStepEarlier: Bool {
        guard let idx = selectedChoiceIndex else { return false }
        return idx + 1 < yearChoices.count
    }

    private var canStepLater: Bool {
        guard let idx = selectedChoiceIndex else { return false }
        return idx > 0
    }

    var body: some View {
        NavigationStack(path: $model.lookBackPath) {
            VStack(spacing: 0) {
                LibraryStatusBanners(model: model)

                if model.phase == .opening {
                    ProgressView("Opening library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            switch filteredData {
                            case .year(let yearData):
                                Text("Shade: pieces finished that day. Green dot: an item finished. Click a day or a month's name.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                monthsGrid(for: yearData)

                                if selectionState.shouldShowUndatedBanner(undatedCount: yearData.totalUndatedCount) {
                                    undatedNoteBanner(for: yearData)
                                }

                                Divider()

                                detailSection(for: yearData)

                            case .undated(let undatedData):
                                undatedFinishesSection(
                                    completions: undatedData.completions,
                                    pieces: undatedData.pieces,
                                    totalCount: undatedData.totalCount
                                )
                            }
                        }
                        .padding(20)
                    }
                }
            }
            .navigationTitle("Look-back")
            .navigationDestination(for: UUID.self) { itemID in
                ItemDetailView(model: model, itemID: itemID)
            }
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    yearStepper

                    Button {
                        showingFilterPopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.hasActiveFilters
                                ? "line.3.horizontal.decrease.circle.fill"
                                : "line.3.horizontal.decrease.circle")
                            Text(filter.activeFilterCount > 0 ? "Filter (\(filter.activeFilterCount))" : "Filter")
                        }
                        .foregroundStyle(filter.hasActiveFilters ? Color.accentColor : Color.primary)
                    }
                    .help("Look-back filters")
                    .popover(isPresented: $showingFilterPopover, arrowEdge: .top) {
                        LookbackFilterPopover(
                            filter: $filter,
                            availableYears: availableYears,
                            onSelectYearChoice: { choice in
                                selectYearChoice(choice)
                            },
                            onDone: {
                                showingFilterPopover = false
                            }
                        )
                    }
                }
            }
        }
    }

    private var yearStepper: some View {
        HStack(spacing: 4) {
            Button {
                stepYearChoice(by: 1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!canStepEarlier)
            .help("Earlier year")

            Text(filter.yearChoice.displayLabel)
                .font(.headline.monospacedDigit())
                .frame(minWidth: filter.yearChoice.isUndated ? 62 : 44)

            Button {
                stepYearChoice(by: -1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!canStepLater)
            .help("Later year")
        }
    }

    private func stepYearChoice(by delta: Int) {
        guard let idx = selectedChoiceIndex else { return }
        let targetIndex = idx + delta
        guard yearChoices.indices.contains(targetIndex) else { return }
        selectYearChoice(yearChoices[targetIndex])
    }

    private func selectYearChoice(_ choice: LookbackYearChoice) {
        guard choice != filter.yearChoice else { return }
        filter.yearChoice = choice
        if case .year(let nextYear) = choice {
            let nextYearData = LookbackBuilder.buildYear(
                nextYear,
                from: items,
                pieces: model.pieces,
                filter: filter,
                today: today
            )
            selectionState.resetForYear(nextYearData.defaultSelection)
        }
    }

    private func monthsGrid(for yearData: LookbackYearData) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: 4),
            alignment: .leading,
            spacing: 18
        ) {
            ForEach(yearData.months) { month in
                MonthCalendarCard(
                    month: month,
                    selection: selectionState.selection,
                    onSelectMonth: {
                        selectionState.select(.month(year: month.year, month: month.month))
                    },
                    onSelectDay: { date in
                        selectionState.select(.day(date))
                    }
                )
            }
        }
    }

    private func undatedNoteBanner(for yearData: LookbackYearData) -> some View {
        let count = yearData.totalUndatedCount
        return HStack(spacing: 8) {
            Image(systemName: "calendar.badge.exclamationmark")
                .foregroundStyle(.secondary)
            Text("\(count) undated \(count == 1 ? "finish" : "finishes")")
                .font(.callout.weight(.medium))
            Text("·")
                .foregroundStyle(.secondary)
            Button(selectionState.undatedToggleLabel) {
                selectionState.toggleUndated(for: yearData)
            }
            .buttonStyle(.link)
            .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func detailSection(for yearData: LookbackYearData) -> some View {
        switch selectionState.selection {
        case .day(let date):
            let dayData = yearData.day(date)
            let monthData = yearData.month(date.month)
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(formattedFullDate(date))
                        .font(.title3.weight(.semibold))

                    if let completions = dayData?.completions, !completions.isEmpty {
                        CompletionTileGrid(completions: completions, coverCache: model.coverCache)
                    } else {
                        Text("No items finished this day.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    if let dayPieces = dayData?.pieces, !dayPieces.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(pieceCountLabel(dayPieces.count))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            PieceListView(pieces: dayPieces)
                        }
                    } else {
                        Text("No pieces.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let monthData {
                    MonthSummaryPanel(month: monthData, coverCache: model.coverCache)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

        case .month(_, let monthNumber):
            if let monthData = yearData.month(monthNumber) {
                HStack(alignment: .top, spacing: 24) {
                    MonthSummaryPanel(
                        month: monthData,
                        coverCache: model.coverCache,
                        titleOverride: "\(monthData.monthName) \(monthData.year)"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(pieceCountLabel(monthData.pieceCount))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                        if monthData.pieces.isEmpty {
                            Text("No pieces this month.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            PieceListView(pieces: monthData.pieces, limit: 200)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

        case .undated:
            undatedFinishesSection(
                completions: yearData.undatedCompletions,
                pieces: yearData.undatedPieces,
                totalCount: yearData.totalUndatedCount
            )
        }
    }

    private func undatedFinishesSection(
        completions: [LookbackCompletion],
        pieces: [Piece],
        totalCount: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Undated finishes · \(totalCount)")
                .font(.title3.weight(.semibold))

            Text("Finishes without a date (such as IMDb ratings, Goodreads rows without a Date Read, clippings without a created date, or Deepwell items without a finish date) cannot be placed on a calendar.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if totalCount == 0 {
                Text(filter.hasActiveFilters ? "No undated finishes match the current filters." : "No undated finishes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                if !completions.isEmpty {
                    CompletionTileGrid(
                        completions: completions,
                        coverCache: model.coverCache
                    )
                }
                if !pieces.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(pieceCountLabel(pieces.count))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        PieceListView(pieces: pieces, limit: 200)
                    }
                }
            }
        }
    }

    private func pieceCountLabel(_ count: Int) -> String {
        count == 1 ? "1 piece" : "\(count) pieces"
    }

    private func formattedFullDate(_ date: CalendarDate) -> String {
        guard let foundationDate = date.date(calendar: LookbackBuilder.defaultCalendar) else {
            return date.isoString
        }
        return foundationDate.formatted(
            .dateTime
                .weekday(.wide)
                .day(.defaultDigits)
                .month(.wide)
                .year(.defaultDigits)
        )
    }
}

private struct MonthCalendarCard: View {
    let month: LookbackMonthData
    let selection: LookbackSelection
    let onSelectMonth: () -> Void
    let onSelectDay: (CalendarDate) -> Void

    private var isMonthSelected: Bool {
        selection == .month(year: month.year, month: month.month)
    }

    private var subtitleText: String {
        let itemsLabel = month.completionCount == 1 ? "1 item" : "\(month.completionCount) items"
        let piecesLabel = month.pieceCount == 1 ? "1 piece" : "\(month.pieceCount) pieces"
        return "\(itemsLabel) · \(piecesLabel)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Button(action: onSelectMonth) {
                    Text(month.monthName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isMonthSelected ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)

                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7),
                spacing: 3
            ) {
                ForEach(Array(month.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }

                ForEach(month.cells) { cell in
                    switch cell {
                    case .empty:
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                    case .day(let day):
                        DaySquareView(
                            day: day,
                            isSelected: selection == .day(day.date),
                            action: { onSelectDay(day.date) }
                        )
                    }
                }
            }
        }
    }
}

private struct DaySquareView: View {
    let day: LookbackDayData
    let isSelected: Bool
    let action: () -> Void

    private static let heatColor = Color(red: 0.184, green: 0.435, blue: 0.369)

    private var effectiveShadeOpacity: Double {
        guard !day.isFuture, day.pieceCount > 0 else { return 0 }
        return 0.15 + 0.85 * min(1, max(0, day.shadeLevel))
    }

    private var fillColor: Color {
        if day.isFuture { return .clear }
        if day.pieceCount > 0 {
            return Self.heatColor.opacity(effectiveShadeOpacity)
        }
        return Color.primary.opacity(0.055)
    }

    private var dayNumberStyle: AnyShapeStyle {
        if day.isFuture {
            return AnyShapeStyle(.quaternary)
        }
        if effectiveShadeOpacity > 0.55 {
            return AnyShapeStyle(Color.white)
        }
        return AnyShapeStyle(.primary)
    }

    private var tooltipText: String {
        let piecesLabel = day.pieceCount == 1 ? "1 piece" : "\(day.pieceCount) pieces"
        if day.completionCount == 0 {
            return day.pieceCount == 0 ? day.date.isoString : "\(day.date.isoString) · \(piecesLabel)"
        }
        let itemsLabel = day.completionCount == 1 ? "1 item" : "\(day.completionCount) items"
        return "\(day.date.isoString) · \(itemsLabel) · \(piecesLabel)"
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(fillColor)

                Text("\(day.dayNumber)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(dayNumberStyle)
                    .padding(3)

                if day.hasCompletion {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                                .overlay(
                                    Circle()
                                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
                                )
                        }
                    }
                    .padding(3)
                }

                if day.isToday {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.green.opacity(0.85), lineWidth: 1.5)
                }

                if isSelected {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.primary, lineWidth: 1.75)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .contentShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .disabled(day.isFuture)
        .help(tooltipText)
    }
}

private struct MonthSummaryPanel: View {
    let month: LookbackMonthData
    let coverCache: CoverCache
    var titleOverride: String? = nil

    private var subtitleText: String {
        let itemsLabel = month.completionCount == 1 ? "1 item" : "\(month.completionCount) items"
        let piecesLabel = month.pieceCount == 1 ? "1 piece" : "\(month.pieceCount) pieces"
        return "\(itemsLabel) finished · \(piecesLabel)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(titleOverride ?? "All of \(month.monthName) \(month.year)")
                    .font(.title3.weight(.semibold))

                Text(subtitleText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if month.completions.isEmpty {
                Text("No items finished this month.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                CompletionTileGrid(completions: month.completions, coverCache: coverCache)
            }

            if month.pieceCount > 0 {
                KindSplitSummaryView(split: month.kindSplit)
                TopSitesTableView(topSites: month.topSites)
            }
        }
    }
}

private struct KindSplitSummaryView: View {
    let split: PieceKindSplit

    private static let articleColor = Color(red: 0.604, green: 0.639, blue: 0.678)
    private static let videoColor = Color(red: 0.753, green: 0.392, blue: 0.420)
    private static let episodeColor = Color(red: 0.420, green: 0.561, blue: 0.753)

    private var countsText: String {
        let a = split.article == 1 ? "1 article" : "\(split.article) articles"
        let v = split.video == 1 ? "1 video" : "\(split.video) videos"
        let e = split.episode == 1 ? "1 episode" : "\(split.episode) episodes"
        return "\(a) · \(v) · \(e)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                let total = max(1, split.total)
                HStack(spacing: 0) {
                    if split.article > 0 {
                        Self.articleColor
                            .frame(width: geo.size.width * CGFloat(split.article) / CGFloat(total))
                    }
                    if split.video > 0 {
                        Self.videoColor
                            .frame(width: geo.size.width * CGFloat(split.video) / CGFloat(total))
                    }
                    if split.episode > 0 {
                        Self.episodeColor
                            .frame(width: geo.size.width * CGFloat(split.episode) / CGFloat(total))
                    }
                }
            }
            .frame(maxWidth: 240, maxHeight: 7)
            .clipShape(Capsule())
            .background(Color.primary.opacity(0.08), in: Capsule())

            Text(countsText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct TopSitesTableView: View {
    let topSites: [SitePieceCount]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Top sites")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Pieces")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 2)

            Divider()

            ForEach(topSites) { entry in
                HStack {
                    Text(entry.site)
                        .font(.callout)
                        .lineLimit(1)
                    Spacer()
                    Text("\(entry.count)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                Divider()
            }
        }
        .frame(maxWidth: 320, alignment: .leading)
    }
}

private struct PieceListView: View {
    let pieces: [Piece]
    var limit: Int = .max

    private var visiblePieces: [Piece] {
        limit == .max ? pieces : Array(pieces.prefix(limit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(visiblePieces) { piece in
                PieceRowView(piece: piece)
                Divider()
            }
            if pieces.count > visiblePieces.count {
                Text("…and \(pieces.count - visiblePieces.count) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
        }
    }
}

private struct PieceRowView: View {
    let piece: Piece

    private var badgeBackground: Color {
        switch piece.kind {
        case .article: Color.secondary.opacity(0.14)
        case .video: Color(red: 0.753, green: 0.392, blue: 0.420).opacity(0.16)
        case .episode: Color(red: 0.420, green: 0.561, blue: 0.753).opacity(0.18)
        }
    }

    private var badgeForeground: Color {
        switch piece.kind {
        case .article: .secondary
        case .video: Color(red: 0.65, green: 0.24, blue: 0.27)
        case .episode: Color(red: 0.24, green: 0.41, blue: 0.65)
        }
    }

    var body: some View {
        Button {
            if let url = piece.sourceURL {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(piece.kind.displayName.lowercased())
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(badgeForeground)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(badgeBackground, in: Capsule())

                VStack(alignment: .leading, spacing: 2) {
                    Text(piece.title)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(piece.siteName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(piece.sourceURL?.absoluteString ?? "Right-click to open note")
        .contextMenu {
            if let url = piece.sourceURL {
                Button("Open Link in Browser") {
                    NSWorkspace.shared.open(url)
                }
            }

            // A piece in both Clippings and Deepwell offers both.
            ForEach(piece.origins, id: \.self) { origin in
                switch origin {
                case .clippings(let fileURL):
                    Button("Open Clipping Note") {
                        NSWorkspace.shared.open(fileURL)
                    }
                case .deepwell(let itemID, let fileURL):
                    Button("Open in Deepwell") {
                        openInDeepwell(itemID: itemID, fileURL: fileURL)
                    }
                }
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(piece.origins.map(\.fileURL))
            }
        }
    }

    private func openInDeepwell(itemID: String, fileURL: URL) {
        // Never open the `.md` with Deepwell: its file-open handler imports files as magazines.
        if let link = DeepwellLink.itemURL(itemID: itemID),
           NSWorkspace.shared.urlForApplication(toOpen: link) != nil {
            NSWorkspace.shared.open(link)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        }
    }
}

private struct CompletionTileGrid: View {
    let completions: [LookbackCompletion]
    let coverCache: CoverCache

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 84, maximum: 96), spacing: 12, alignment: .top)],
            alignment: .leading,
            spacing: 14
        ) {
            ForEach(completions) { completion in
                NavigationLink(value: completion.itemID) {
                    CompletionCoverTile(completion: completion, coverCache: coverCache)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct CompletionCoverTile: View {
    let completion: LookbackCompletion
    let coverCache: CoverCache

    @State private var image: NSImage?

    private var isSquareCover: Bool {
        completion.itemType == .album || completion.itemType == .podcast
    }

    private var coverURL: URL? {
        if let raw = completion.ids["cover_url"], let url = URL(string: raw) {
            return url
        }
        if let coverID = completion.ids["open_library_cover"] ?? completion.ids["cover_id"],
           !coverID.isEmpty {
            return URL(string: "https://covers.openlibrary.org/b/id/\(coverID)-M.jpg")
        }
        if let editionOLID = completion.ids["open_library_edition"], !editionOLID.isEmpty {
            return URL(string: "https://covers.openlibrary.org/b/olid/\(editionOLID)-M.jpg")
        }
        return nil
    }

    private var fallbackBackgroundColor: Color {
        var hash = 0
        for scalar in completion.itemTitle.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) % 360
        }
        let positiveHue = Double((hash + 360) % 360) / 360.0
        let brightness: Double = completion.itemType == .film ? 0.34 : 0.44
        return Color(hue: positiveHue, saturation: 0.40, brightness: brightness)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    fallbackBackgroundColor
                        .overlay(alignment: .topLeading) {
                            Text(completion.itemType.displayName)
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(5)
                        }
                        .overlay(alignment: .bottomLeading) {
                            Text(completion.itemTitle)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(3)
                                .padding(6)
                        }
                }
            }
            .frame(width: 68, height: isSquareCover ? 68 : 100)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
            )

            Text(completion.displayTitle)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            HStack(spacing: 4) {
                Text(completion.origin.displayName)
                if let format = completion.format {
                    Text("· \(format.displayName)")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)

            if completion.isApproximate {
                VStack(alignment: .leading, spacing: 1) {
                    if let approx = completion.approximateLabel {
                        Text(approx)
                            .font(.caption2.weight(.medium))
                    }
                    Text("approximate")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                .help("Approximate date (\(completion.precision.rawValue) precision)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: coverURL) {
            image = nil
            guard let coverURL else { return }
            if let data = try? await coverCache.data(for: coverURL),
               let decoded = NSImage(data: data) {
                image = decoded
            }
        }
    }
}

private struct LookbackFilterPopover: View {
    @Binding var filter: LookbackFilter
    let availableYears: [Int]
    let onSelectYearChoice: (LookbackYearChoice) -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("Year")
                FlowLayout(spacing: 6) {
                    ForEach(availableYears, id: \.self) { year in
                        let choice = LookbackYearChoice.year(year)
                        FilterChipButton(
                            title: String(year),
                            isSelected: filter.yearChoice == choice
                        ) {
                            onSelectYearChoice(choice)
                        }
                    }

                    FilterChipButton(
                        title: "Undated",
                        isSelected: filter.yearChoice == .undated
                    ) {
                        onSelectYearChoice(.undated)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("Types")
                FlowLayout(spacing: 6) {
                    ForEach(ItemType.allCases, id: \.self) { type in
                        FilterChipButton(
                            title: type.pluralName,
                            isSelected: filter.types.contains(type)
                        ) {
                            filter.toggleType(type)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("Pieces")
                Picker("Pieces", selection: $filter.showPieces) {
                    Text("Shown").tag(true)
                    Text("Hidden").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("Rating")
                FlowLayout(spacing: 6) {
                    FilterChipButton(
                        title: "Any",
                        isSelected: filter.minimumRating == nil
                    ) {
                        filter.minimumRating = nil
                    }
                    ForEach(1...5, id: \.self) { stars in
                        FilterChipButton(
                            title: LookbackFilter.ratedLabel(stars),
                            isSelected: filter.minimumRating == stars
                        ) {
                            filter.minimumRating = stars
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("Search")
                HStack(spacing: 6) {
                    TextField("Titles and sites", text: $filter.query)
                        .textFieldStyle(.roundedBorder)

                    if !filter.query.isEmpty {
                        Button {
                            filter.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                    }
                }
            }

            Divider()

            HStack {
                Button("Reset") {
                    filter.reset()
                }
                .disabled(!filter.hasActiveFilters)

                Spacer()

                Button("Done") {
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .tracking(0.5)
    }
}

private struct FilterChipButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            maxUsedWidth = max(maxUsedWidth, currentX + size.width)
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(
            width: maxWidth.isFinite ? maxWidth : maxUsedWidth,
            height: currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
