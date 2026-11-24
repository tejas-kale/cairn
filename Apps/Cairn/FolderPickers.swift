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
        // The default, iCloud Drive › Deepwell, still needs the owner's grant, so the panel starts there.
        // The sandbox may not see that folder before it is granted, so the panel (which runs outside the
        // sandbox) decides whether it exists, and opens its usual folder when it does not.
        panel.directoryURL = model.deepwellFolderURL ?? BookmarkStore.makeDefaultDeepwellURL()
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
