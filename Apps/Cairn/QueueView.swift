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

    private var today: CalendarDate {
        .today()
    }

    private var allQueuedEntries: [RankedQueueItem<StoredItem>] {
        model.queuedEntries(typeFilter: nil)
    }

    private var visibleEntries: [RankedQueueItem<StoredItem>] {
        model.queuedEntries(typeFilter: typeFilter)
    }

    private var liftedEntries: [LiftedQueueItem<StoredItem>] {
        model.liftedQueueEntries(typeFilter: typeFilter, today: today)
    }

    private var regularEntries: [RankedQueueItem<StoredItem>] {
        let liftedIDs = Set(liftedEntries.map(\.id))
        return visibleEntries.filter { !liftedIDs.contains($0.id) }
    }

    private var missedItems: [StoredItem] {
        model.missedDeadlineItems(today: today)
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

                if model.phase != .opening && !missedItems.isEmpty {
                    MissedDeadlinesBanner(model: model, items: missedItems)
                    Divider()
                }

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
                        if !liftedEntries.isEmpty {
                            Section("Time to start") {
                                ForEach(liftedEntries) { lifted in
                                    let stored = lifted.element
                                    NavigationLink(value: stored.id) {
                                        QueueItemRow(
                                            rank: lifted.rank,
                                            stored: stored,
                                            liftReason: lifted.reason,
                                            today: today,
                                            onLookUpAgain: { model.openLookUpAgain(for: stored) }
                                        )
                                    }
                                    .tag(stored.id)
                                    .contextMenu { queueContextMenu(for: stored) }
                                }
                            }
                        }

                        if !regularEntries.isEmpty {
                            Section(liftedEntries.isEmpty ? "" : "Queue") {
                                ForEach(regularEntries) { entry in
                                    let stored = entry.element
                                    NavigationLink(value: stored.id) {
                                        QueueItemRow(
                                            rank: entry.rank,
                                            stored: stored,
                                            liftReason: nil,
                                            today: today,
                                            onLookUpAgain: { model.openLookUpAgain(for: stored) }
                                        )
                                    }
                                    .tag(stored.id)
                                    .contextMenu { queueContextMenu(for: stored) }
                                }
                                .onMove { offsets, destination in
                                    model.moveQueueItems(
                                        fromOffsets: offsets,
                                        toOffset: destination,
                                        visibleIDs: regularEntries.map(\.id),
                                        undoManager: undoManager
                                    )
                                }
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
                    Button {
                        model.showingMoodSheet = true
                    } label: {
                        Label("Pick for me", systemImage: "sparkles")
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(model.phase == .opening)
                    .help("Suggest queued or paused items for your mood (⇧⌘P)")
                }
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

    @ViewBuilder
    private func queueContextMenu(for stored: StoredItem) -> some View {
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

private struct MissedDeadlinesBanner: View {
    let model: AppModel
    let items: [StoredItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .foregroundStyle(.orange)
                Text(items.count == 1 ? "Missed deadline" : "Missed deadlines (\(items.count))")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            ForEach(items) { stored in
                MissedDeadlineRow(model: model, stored: stored)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.08))
    }
}

private struct MissedDeadlineRow: View {
    let model: AppModel
    let stored: StoredItem

    @State private var showingNewDatePopover = false
    @State private var chosenDate = Date()

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.queuePath.append(stored.id)
            } label: {
                HStack(spacing: 8) {
                    Text(stored.item.title)
                        .font(.callout.weight(.medium))

                    Text("missed")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.orange.opacity(0.16), in: Capsule())

                    if let deadline = stored.item.deadline {
                        let notePart = (deadline.note?.isEmpty == false) ? " (\(deadline.note!))" : ""
                        Text("\(DeadlineEngine.shortDateString(deadline.date))\(notePart)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if stored.item.status != .queued {
                        Text(stored.item.status.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            HStack(spacing: 6) {
                Button("Keep") {
                    model.keepMissedDeadline(for: stored)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Keep item and clear its deadline")

                Button("New date") {
                    chosenDate = Date()
                    showingNewDatePopover = true
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .popover(isPresented: $showingNewDatePopover) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("New deadline")
                            .font(.headline)

                        DatePicker(
                            "Finish by",
                            selection: $chosenDate,
                            in: Date()...,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)

                        HStack {
                            Spacer()
                            Button("Cancel") {
                                showingNewDatePopover = false
                            }
                            Button("Save") {
                                model.updateMissedDeadline(for: stored, to: CalendarDate(date: chosenDate))
                                showingNewDatePopover = false
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(14)
                    .frame(width: 260)
                }

                Button("Drop", role: .destructive) {
                    model.dropMissedDeadline(for: stored)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Drop this item")
            }
        }
    }
}

private struct QueueItemRow: View {
    let rank: Int
    let stored: StoredItem
    let liftReason: String?
    let today: CalendarDate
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

                if let liftReason {
                    Text(liftReason)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Spacer()

            if let deadline = stored.item.deadline {
                let isMissed = deadline.date < today
                Text(isMissed ? "missed" : "by \(DeadlineEngine.shortDateString(deadline.date))")
                    .font(.caption)
                    .foregroundStyle(isMissed ? .orange : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        isMissed ? AnyShapeStyle(.orange.opacity(0.14)) : AnyShapeStyle(.quaternary),
                        in: Capsule()
                    )
            }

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
