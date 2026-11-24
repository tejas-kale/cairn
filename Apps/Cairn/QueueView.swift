import AppKit
import SwiftUI
import CairnLibrary
import CairnModel

struct QueueView: View {
    let model: AppModel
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
        VStack(spacing: 0) {
            if model.isLocalFallback {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(.secondary)
                    Text("iCloud Drive is unavailable. Cairn is using a local library folder on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.quaternary.opacity(0.4))
                Divider()
            }

            if let error = model.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.callout)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.orange.opacity(0.12))
                Divider()
            }

            if model.phase == .opening {
                ProgressView("Opening library…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.queuedItems.isEmpty {
                ContentUnavailableView {
                    Label("Queue is empty", systemImage: "list.bullet")
                } description: {
                    Text("Add a book, film, series, album, podcast, or course by hand to start your queue.")
                } actions: {
                    Button("Add by hand") {
                        model.showingAddByHand = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.queuedItems, id: \.id, selection: $selectedItemID) { stored in
                    QueueItemRow(stored: stored)
                        .tag(stored.id)
                        .contextMenu {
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

private struct QueueItemRow: View {
    let stored: StoredItem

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

            Text(stored.item.type.displayName)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }
        .padding(.vertical, 4)
    }
}
