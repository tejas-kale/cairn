import AppKit
import SwiftUI
import CairnLibrary
import CairnModel

struct QueueView: View {
    @Bindable var model: AppModel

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
                        Text("Add a book, film, series, album, podcast, or course by hand to start your queue.")
                    } actions: {
                        Button("Add by hand") {
                            model.showingAddByHand = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(model.queuedItems) { stored in
                        NavigationLink(value: stored.id) {
                            QueueItemRow(stored: stored)
                        }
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
                            Divider()
                            Button("Open in Editor") {
                                NSWorkspace.shared.open(stored.url)
                            }
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([stored.url])
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .navigationTitle("Queue")
            .navigationDestination(for: UUID.self) { itemID in
                ItemDetailView(model: model, itemID: itemID)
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
