import AppKit
import SwiftUI
import CairnLibrary
import CairnModel

struct NowView: View {
    @Bindable var model: AppModel

    private var inProgressItems: [StoredItem] {
        model.nowItems.filter { $0.item.status == .inProgress }
    }

    private var pausedItems: [StoredItem] {
        model.nowItems.filter { $0.item.status == .paused }
    }

    var body: some View {
        NavigationStack(path: $model.nowPath) {
            VStack(spacing: 0) {
                LibraryStatusBanners(model: model)

                if model.phase == .opening {
                    ProgressView("Opening library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.nowItems.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing in progress", systemImage: "play.circle")
                    } description: {
                        Text("Start an item from your Queue to track progress, pause, finish, or drop it here.")
                    } actions: {
                        Button("Go to Queue") {
                            model.selectedSection = .queue
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        if !inProgressItems.isEmpty {
                            Section("In progress") {
                                ForEach(inProgressItems) { stored in
                                    NowItemRow(model: model, stored: stored)
                                }
                            }
                        }
                        if !pausedItems.isEmpty {
                            Section("Paused") {
                                ForEach(pausedItems) { stored in
                                    NowItemRow(model: model, stored: stored)
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .navigationTitle("Now")
            .navigationDestination(for: UUID.self) { itemID in
                ItemDetailView(model: model, itemID: itemID)
            }
        }
    }
}

private struct NowItemRow: View {
    let model: AppModel
    let stored: StoredItem

    @State private var showingProgressPopover = false
    @State private var showingFinishPopover = false
    @State private var showingDropPopover = false

    private var item: Item { stored.item }
    private var openAttempt: Attempt? { item.openAttempt }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                model.nowPath.append(stored.id)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(item.title)
                                .font(.headline)

                            Text(item.type.displayName)
                                .font(.caption)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())

                            if let format = openAttempt?.format {
                                Text(format.displayName)
                                    .font(.caption)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.quaternary.opacity(0.6), in: Capsule())
                            }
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
                            if let progress = openAttempt?.progress {
                                Text("· \(progress.displayString)")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .font(.subheadline)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let openAttempt {
                HStack(spacing: 6) {
                    if openAttempt.paused {
                        Button("Resume") {
                            model.resumeAttempt(for: stored)
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button("Pause") {
                            model.pauseAttempt(for: stored)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }

                    if item.type.supportsProgress {
                        Button("Progress") {
                            showingProgressPopover = true
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .popover(isPresented: $showingProgressPopover) {
                            ProgressEditorPopover(item: item, openAttempt: openAttempt) { progress in
                                model.logProgress(progress, for: stored)
                            }
                        }
                    }

                    Button("Finish") {
                        showingFinishPopover = true
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(!item.canFinish)
                    .help(
                        item.canFinish
                            ? "Finish this attempt"
                            : "Ongoing series and podcasts cannot be finished — mark as a bounded run or drop instead."
                    )
                    .popover(isPresented: $showingFinishPopover) {
                        DateConfirmPopover(
                            title: "Finish \(item.type.displayName.lowercased())",
                            message: nil,
                            confirmTitle: "Finish",
                            isDestructive: false
                        ) { date in
                            model.finishAttempt(for: stored, on: date)
                        }
                    }

                    Button("Drop") {
                        showingDropPopover = true
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .popover(isPresented: $showingDropPopover) {
                        DateConfirmPopover(
                            title: "Drop \(item.type.displayName.lowercased())",
                            message: "Any progress reached will be kept on the attempt.",
                            confirmTitle: "Drop",
                            isDestructive: true
                        ) { date in
                            model.dropAttempt(for: stored, on: date)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Open Details") {
                model.nowPath.append(stored.id)
            }
            Button("Open in Editor") {
                NSWorkspace.shared.open(stored.url)
            }
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([stored.url])
            }
        }
    }
}
