import AppKit
import SwiftUI
import CairnModel

/// Settings › Sources: the Clippings and Deepwell folders, and which sites are videos, episodes or Deepwell only.
struct SourcesSettingsTab: View {
    let model: AppModel

    var body: some View {
        SettingsTabForm {
            Section {
                LabeledContent {
                    FolderMenu(
                        url: model.clippingsFolderURL,
                        resetTitle: "Reset to Default",
                        canReset: model.isUsingCustomClippingsBookmark,
                        choose: { FolderPickers.chooseClippingsFolder(model: model) },
                        reset: { model.resetClippingsFolderToDefault() }
                    )
                } label: {
                    SettingsRowLabel(title: "Clippings", caption: "Markdown notes Cairn reads but never changes")
                }

                LabeledContent {
                    FolderMenu(
                        url: model.deepwellFolderURL,
                        resetTitle: "Clear",
                        canReset: model.deepwellFolderURL != nil || model.isUsingCustomDeepwellBookmark,
                        choose: { FolderPickers.chooseDeepwellFolder(model: model) },
                        reset: { model.clearDeepwellFolder() }
                    )
                } label: {
                    SettingsRowLabel(title: "Deepwell library", caption: "iCloud Drive › Deepwell. Cairn reads finished items.")
                }
            } header: {
                Text("Folders")
            } footer: {
                folderFooter
            }

            Section {
                SiteKindsTable(model: model)
            } header: {
                Text("Site Kinds")
            } footer: {
                Text("Subdomains match automatically. Any other site counts as an article. Changes save straight away to Cairn.yaml.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var folderFooter: some View {
        let statuses = [model.clippingsStatusMessage, model.deepwellStatusMessage].compactMap { $0 }
        if statuses.isEmpty {
            Text("Each folder menu shows the full path.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text(statuses.joined(separator: " "))
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

/// A pop-up button showing a folder's icon and name. Its menu holds the full path and the folder actions.
private struct FolderMenu: View {
    let url: URL?
    let resetTitle: String
    let canReset: Bool
    let choose: () -> Void
    let reset: () -> Void

    private var name: String {
        guard let url else { return "Not chosen" }
        return FileManager.default.displayName(atPath: url.path)
    }

    private var icon: NSImage {
        let image = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .folder)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    var body: some View {
        Menu {
            if let url {
                Text(url.path)
                Divider()
            }
            Button("Choose…", action: choose)
            Button("Show in Finder") {
                if let url {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            .disabled(url == nil)
            Divider()
            Button(resetTitle, action: reset)
                .disabled(!canReset)
        } label: {
            Label {
                Text(name)
            } icon: {
                Image(nsImage: icon)
            }
            .labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .help(url?.path ?? "No folder chosen")
    }
}

/// The Site Kinds table. Adding, removing or changing a kind saves at once; typing a site name saves
/// after a short pause, on Return, or when the field loses focus. Nothing is written until the owner edits.
private struct SiteKindsTable: View {
    let model: AppModel

    @State private var rows: [SiteKindRow] = []
    @State private var selection: SiteKindRow.ID?
    @State private var hasEdits = false
    @State private var pendingSave: Task<Void, Never>?
    @FocusState private var focusedRow: SiteKindRow.ID?

    private var isOpening: Bool { model.phase == .opening }
    private var savedLists: SiteLists { model.snapshot.config.siteLists }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Table(rows, selection: $selection) {
                TableColumn("Site") { row in
                    TextField("Site", text: hostBinding(row.id), prompt: Text("example.com"))
                        .labelsHidden()
                        .focused($focusedRow, equals: row.id)
                        .onSubmit { save() }
                }
                TableColumn("Kind") { row in
                    Picker("Kind", selection: kindBinding(row.id)) {
                        ForEach(SiteKind.allCases, id: \.self) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .width(130)
            }
            .frame(height: 190)
            .disabled(isOpening)

            HStack(spacing: 0) {
                Button {
                    addRow()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 18)
                }
                .help("Add a site")

                Divider()
                    .frame(height: 16)

                Button {
                    removeSelectedRow()
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 22, height: 18)
                }
                .help("Remove the selected site")
                .disabled(selection == nil)

                Spacer()

                Button("Reset to Defaults") {
                    pendingSave?.cancel()
                    rows = SiteLists.default.rows
                    selection = nil
                    hasEdits = false
                    model.updateSiteLists(.default)
                }
                .disabled(savedLists == .default && SiteLists(rows: rows) == .default)
            }
            .buttonStyle(.borderless)
            .padding(.top, 6)
            .disabled(isOpening)
        }
        .onAppear { rows = savedLists.rows }
        .onChange(of: savedLists) { _, updated in
            // An unsaved draft wins over a refresh from disk; the draft's save brings the two back together.
            if !hasEdits && SiteLists(rows: rows) != updated {
                rows = updated.rows
            }
        }
        .onChange(of: focusedRow) { _, _ in save() }
        .onDisappear { save() }
    }

    private func hostBinding(_ id: SiteKindRow.ID) -> Binding<String> {
        Binding(
            get: { rows.first { $0.id == id }?.host ?? "" },
            set: { newValue in
                guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
                guard rows[index].host != newValue else { return }
                rows[index].host = newValue
                hasEdits = true
                scheduleSave()
            }
        )
    }

    private func kindBinding(_ id: SiteKindRow.ID) -> Binding<SiteKind> {
        Binding(
            get: { rows.first { $0.id == id }?.kind ?? .video },
            set: { newValue in
                guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
                guard rows[index].kind != newValue else { return }
                rows[index].kind = newValue
                hasEdits = true
                save()
            }
        )
    }

    private func addRow() {
        let row = SiteKindRow(host: "", kind: .video)
        rows.append(row)
        selection = row.id
        focusedRow = row.id
    }

    private func removeSelectedRow() {
        guard let selection else { return }
        rows.removeAll { $0.id == selection }
        self.selection = nil
        hasEdits = true
        save()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    /// Writes the owner's edits to Cairn.yaml, and shows each host as stored once its field is left.
    private func save() {
        pendingSave?.cancel()
        guard hasEdits, !isOpening else { return }
        for index in rows.indices where rows[index].id != focusedRow {
            if let host = SiteLists.normalizedHost(rows[index].host) {
                rows[index].host = host
            }
        }
        let lists = SiteLists(rows: rows)
        hasEdits = false
        guard lists != savedLists else { return }
        model.updateSiteLists(lists)
    }
}
