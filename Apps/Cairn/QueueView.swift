import AppKit
import SwiftUI
import CairnLibrary
import CairnModel
import CairnQueue

struct QueueView: View {
    @Bindable var model: AppModel
    @Environment(\.undoManager) private var undoManager
    @State private var selectedItemID: UUID?
    @State private var typeFilter: ItemType?

    private var allQueuedEntries: [RankedQueueItem<StoredItem>] {
        model.queuedEntries(typeFilter: nil)
    }

    private var visibleEntries: [RankedQueueItem<StoredItem>] {
        model.queuedEntries(typeFilter: typeFilter)
    }

    private var selectedItem: StoredItem? {
        guard let selectedItemID else { return nil }
        return visibleEntries.first { $0.id == selectedItemID }?.element
    }

    private func delete(_ item: StoredItem) {
        if selectedItemID == item.id {
            selectedItemID = nil
        }
        model.deleteItem(item, undoManager: undoManager)
    }

    var body: some View {
        NavigationStack(path: $model.queuePath) {
            VStack(spacing: 0) {
                LibraryStatusBanners(model: model)

                if model.phase != .opening && !allQueuedEntries.isEmpty {
                    typeFilterBar
                    Divider()
                }

                if model.phase == .opening {
                    ProgressView("Opening library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if allQueuedEntries.isEmpty {
                    ContentUnavailableView {
                        Label("Queue is empty", systemImage: "list.bullet")
                    } description: {
                        Text("Search by title or ISBN, or add an item by hand to start your queue.")
                    } actions: {
                        Button("Add Item") {
                            model.openAddSheet()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleEntries.isEmpty {
                    ContentUnavailableView {
                        Label(
                            "No queued \(typeFilter?.pluralName.lowercased() ?? "items")",
                            systemImage: "line.3.horizontal.decrease.circle"
                        )
                    } description: {
                        Text("Switch the filter back to All to see the rest of your queue.")
                    } actions: {
                        Button("Show All") {
                            typeFilter = nil
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(selection: $selectedItemID) {
                        ForEach(visibleEntries) { entry in
                            let stored = entry.element
                            NavigationLink(value: stored.id) {
                                QueueItemRow(rank: entry.rank, stored: stored) {
                                    model.openLookUpAgain(for: stored)
                                }
                            }
                            .tag(stored.id)
                            .contextMenu {
                                Button("Open Details") {
                                    model.queuePath.append(stored.id)
                                }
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
                                Menu("Move") {
                                    ForEach(QueuePlacement.allCases) { placement in
                                        Button("Move to \(placement.displayName)") {
                                            model.moveQueueItem(stored.id, to: placement, undoManager: undoManager)
                                        }
                                    }
                                }
                                if !stored.item.hasMatch {
                                    Divider()
                                    Button("Look up again…") {
                                        model.openLookUpAgain(for: stored)
                                    }
                                }
                                Divider()
                                Button("Open in Editor") {
                                    NSWorkspace.shared.open(stored.url)
                                }
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([stored.url])
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    delete(stored)
                                }
                            }
                        }
                        .onMove { offsets, destination in
                            model.moveQueueItems(
                                fromOffsets: offsets,
                                toOffset: destination,
                                visibleIDs: visibleEntries.map(\.id),
                                undoManager: undoManager
                            )
                        }
                    }
                    .listStyle(.inset)
                    .onDeleteCommand {
                        if let selectedItem {
                            delete(selectedItem)
                        }
                    }
                }
            }
            .navigationTitle("Queue")
            .navigationDestination(for: UUID.self) { itemID in
                ItemDetailView(model: model, itemID: itemID)
            }
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button(role: .destructive) {
                        if let selectedItem {
                            delete(selectedItem)
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(selectedItem == nil)
                    .help("Delete selected item")
                }
            }
        }
    }

    private var typeFilterBar: some View {
        HStack {
            Picker("Filter", selection: $typeFilter) {
                Text("All").tag(ItemType?.none)
                ForEach(ItemType.allCases, id: \.self) { type in
                    Text(type.pluralName).tag(ItemType?.some(type))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct QueueItemRow: View {
    let rank: Int
    let stored: StoredItem
    let onLookUpAgain: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(rank)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 26, alignment: .trailing)

            VStack(alignment: .leading, spacing: 3) {
                Text(stored.item.title)
                    .font(.headline)

                HStack(spacing: 6) {
                    if let creator = stored.item.creator, !creator.isEmpty {
                        Text(creator)
                            .foregroundStyle(.secondary)
                    }
                    if let year = stored.item.year {
                        Text(String(year))
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.subheadline)
            }

            Spacer()

            if !stored.item.hasMatch {
                Button("Look up again", action: onLookUpAgain)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(stored.item.type.displayName)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }
        .padding(.vertical, 4)
    }
}
