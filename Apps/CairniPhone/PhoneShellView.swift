import SwiftUI
import UIKit
import CairnModel
import CairnLibrary

struct PhoneShellView: View {
    @Bindable var model: PhoneLibraryModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            Tab("Today", systemImage: "sun.max", value: PhoneTab.today) {
                PhoneTabPage(model: model, title: "Today", path: $model.todayPath) {
                    PhoneTodayPage(model: model)
                        .task { await model.prepareSessions() }
                }
            }
            .badge(model.today.attentionCount)
            Tab("Now", systemImage: "play.circle", value: PhoneTab.now) {
                PhoneTabPage(model: model, title: "Now", path: $model.nowPath) {
                    NowPage(model: model)
                }
            }
            Tab("Settings", systemImage: "gearshape", value: PhoneTab.settings) {
                PhoneTabPage(model: model, title: "Settings", path: .constant([])) {
                    PhoneSettingsPage(model: model)
                }
            }
        }
        .tint(.accentColor)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 96)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.snappy, value: model.toast)
        .alert(
            "Finish the series?",
            isPresented: Binding(
                get: { model.seriesFinishOffer != nil },
                set: { if !$0 { model.seriesFinishOffer = nil } }
            ),
            presenting: model.seriesFinishOffer
        ) { _ in
            Button("Finish") { model.confirmSeriesFinish() }
            Button("Not Yet", role: .cancel) { model.seriesFinishOffer = nil }
        } message: { offer in
            Text("That was the last episode of \(offer.title). Finishing ends this attempt on \(offer.date.shortDisplay).")
        }
    }
}

private struct PhoneTabPage<Content: View>: View {
    var model: PhoneLibraryModel
    var title: String
    @Binding var path: [UUID]
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.phase == .opening {
                    ProgressView("Opening library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    content()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .top, spacing: 0) {
                PhoneLibraryBanners(model: model)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: UUID.self) { id in
                PhoneItemPage(model: model, itemID: id)
            }
        }
    }
}

private struct NowPage: View {
    var model: PhoneLibraryModel

    var body: some View {
        if model.inProgressRows.isEmpty && model.pausedRows.isEmpty {
            ContentUnavailableView {
                Label("Nothing in progress", systemImage: "play.circle")
            } description: {
                Text("In-progress and paused items from your library show up here.")
            }
        } else {
            List {
                if !model.inProgressRows.isEmpty {
                    nowSection("In progress", rows: model.inProgressRows)
                }
                if !model.pausedRows.isEmpty {
                    nowSection("Paused", rows: model.pausedRows)
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    @ViewBuilder
    private func nowSection(_ title: String, rows: [NowListRow]) -> some View {
        Section {
            ForEach(rows) { row in
                NavigationLink(value: row.id) {
                    NowRow(row: row)
                }
            }
        } header: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
        }
    }
}

private struct NowRow: View {
    let row: NowListRow

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TypeTile(type: row.type)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Text(row.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let fraction = row.fractionComplete {
                    NowProgressBar(fraction: fraction)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct NowProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Color(uiColor: .tertiarySystemFill))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(0, geo.size.width * fraction))
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

struct TypeTile: View {
    let type: ItemType

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch type {
        case .book: "book.closed"
        case .film: "film"
        case .series: "tv"
        case .album: "music.note"
        case .podcast: "waveform"
        case .course: "graduationcap"
        }
    }

    private var color: Color {
        switch type {
        case .book: Color(red: 46 / 255, green: 125 / 255, blue: 91 / 255)
        case .film: Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
        case .series: Color(red: 175 / 255, green: 82 / 255, blue: 222 / 255)
        case .album: Color(red: 255 / 255, green: 55 / 255, blue: 95 / 255)
        case .podcast: Color(red: 94 / 255, green: 92 / 255, blue: 230 / 255)
        case .course: Color(red: 0, green: 122 / 255, blue: 1)
        }
    }
}

private struct PhoneLibraryBanners: View {
    var model: PhoneLibraryModel

    var body: some View {
        VStack(spacing: 0) {
            if let availability = model.availability, let text = availability.statusBanner(on: "iPhone") {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(.secondary)
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.4))
            }
            if let error = model.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.12))
            }
        }
    }
}
