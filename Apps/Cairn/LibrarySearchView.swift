import SwiftUI
import CairnLibrary
import CairnModel

/// Results for the toolbar library search: every item matching the query, across Queue, Now and Look-back.
struct LibrarySearchView: View {
    @Bindable var model: AppModel

    private var groups: [(status: ItemStatus, items: [StoredItem])] {
        let results = model.librarySearchResults
        let order: [ItemStatus] = [.inProgress, .paused, .queued, .done, .dropped]
        return order.compactMap { status in
            let items = results.filter { $0.item.status == status }
            return items.isEmpty ? nil : (status, items)
        }
    }

    var body: some View {
        Group {
            if groups.isEmpty {
                ContentUnavailableView.search(text: model.librarySearchText)
            } else {
                List {
                    ForEach(groups, id: \.status) { group in
                        Section(group.status.displayName) {
                            ForEach(group.items) { stored in
                                LibrarySearchRow(stored: stored) {
                                    model.openSearchResult(id: stored.id)
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Search")
    }
}

private struct LibrarySearchRow: View {
    let stored: StoredItem
    let open: () -> Void

    private var item: Item { stored.item }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(item.title)
                            .font(.headline)
                        Text(item.type.displayName)
                            .font(.caption)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    HStack(spacing: 8) {
                        if let creator = item.creator, !creator.isEmpty {
                            Text(creator)
                                .foregroundStyle(.secondary)
                        }
                        if let year = item.year {
                            Text(String(year))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .font(.subheadline)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
