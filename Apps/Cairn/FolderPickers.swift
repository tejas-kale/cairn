import AppKit
import CairnLibrary

/// Open panels for the Clippings and Deepwell folders, shared by Settings and the first-run guide.
@MainActor
enum FolderPickers {
    /// Asks for the Clippings folder and saves it; returns whether one was chosen.
    @discardableResult
    static func chooseClippingsFolder(model: AppModel) -> Bool {
        let panel = folderPanel(title: "Choose Clippings Folder")
        panel.directoryURL = model.clippingsFolderURL
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        model.setClippingsFolder(url)
        return true
    }

    /// Asks for Deepwell's library folder and saves it; returns whether one was chosen.
    @discardableResult
    static func chooseDeepwellFolder(model: AppModel) -> Bool {
        let panel = folderPanel(title: "Choose Deepwell Library Folder")
        if let currentURL = model.deepwellFolderURL {
            panel.directoryURL = currentURL
        } else {
            let defaultURL = BookmarkStore.makeDefaultDeepwellURL()
            if FileManager.default.fileExists(atPath: defaultURL.path) {
                panel.directoryURL = defaultURL
            }
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        model.setDeepwellFolder(url)
        return true
    }

    private static func folderPanel(title: String) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        return panel
    }
}
