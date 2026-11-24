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
            detailContent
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
        .sheet(item: $model.activeAddSheet) { mode in
            SearchAddSheet(model: model, mode: mode)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection {
        case .queue:
            QueueView(model: model)
                .navigationTitle("Queue")
        case .now:
            ContentUnavailableView(
                "Now",
                systemImage: "play.circle",
                description: Text("Items in progress or paused will appear here.")
            )
            .navigationTitle("Now")
        case .lookBack:
            ContentUnavailableView(
                "Look-back",
                systemImage: "calendar",
                description: Text("Your monthly look-back calendars of completions and pieces will appear here.")
            )
            .navigationTitle("Look-back")
        }
    }
}
