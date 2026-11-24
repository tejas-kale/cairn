import AppKit
import SwiftUI
import CairnLibrary
import CairnModel

struct QueueView: View {
    @Bindable var model: AppModel
    @Environment(\.undoManager) private var undoManager
    @State private var selectedItemID: UUID?

    private var selectedItem: StoredItem? {
        guard let selectedItemID else { return nil }
        return model.queuedItems.first { $0.id == selectedItemID }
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

                if model.phase == .opening {
                    ProgressView("Opening library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.queuedItems.isEmpty {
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
                } else {
                    List(model.queuedItems, id: \.id, selection: $selectedItemID) { stored in
                        NavigationLink(value: stored.id) {
                            QueueItemRow(stored: stored) {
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
}

private struct QueueItemRow: View {
    let stored: StoredItem
    let onLookUpAgain: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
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
