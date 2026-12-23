import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(SidebarSection.allCases, selection: Binding(
                get: { model.selectedSection },
                set: { if let s = $0 { model.selectedSection = s } }
            )) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 240)
        } detail: {
            if model.librarySearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                detailContent
            } else {
                LibrarySearchView(model: model)
            }
        }
        .searchable(text: $model.librarySearchText, placement: .toolbar, prompt: "Search library")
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
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh library from disk")

                Button {
                    model.openAddSheet()
                } label: {
                    Label("Add Item", systemImage: "plus")
                }
                .disabled(model.phase == .opening)
                .help("Add an item by search, ISBN, or by hand")
            }
        }
        .sheet(item: $model.activeAddSheet, onDismiss: {
            model.presentNextSharedURLIfNeeded()
        }) { mode in
            SearchAddSheet(model: model, mode: mode)
        }
        .sheet(isPresented: $model.showingMoodSheet) {
            MoodSheet(model: model)
        }
        .sheet(item: $model.activeReviewSheet) { sheet in
            ImportReviewView(model: model, initialURL: sheet.url)
        }
        .sheet(isPresented: Binding(
            get: { model.firstRunGuide != nil },
            set: { if !$0 { model.dismissFirstRun() } }
        ), onDismiss: {
            model.firstRunDidClose()
        }) {
            if let step = model.firstRunGuide?.step {
                FirstRunView(model: model, step: step)
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection {
        case .queue:
            QueueView(model: model)
        case .now:
            NowView(model: model)
        case .lookBack:
            LookbackView(model: model)
        }
    }
}
