import AppKit
import Foundation

/// Configuration shared between the Cairn app and its macOS Share Extension.
/// The sandboxed extension drops shared URLs into the app-group container's `Inbox/` directory
/// and wakes the main app via `cairn://inbox`.
enum SharedConfig {
    /// From the bundle's Info.plist `CairnAppGroup` (`$(TeamIdentifierPrefix)dev.cairn`).
    static var appGroupID: String {
        (Bundle.main.object(forInfoDictionaryKey: "CairnAppGroup") as? String) ?? "dev.cairn"
    }

    static var inboxDirectory: URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return group.appendingPathComponent("Inbox", isDirectory: true)
        }
        // Unsigned/CI builds have no group container; fall back so nothing crashes.
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cairn/Inbox", isDirectory: true)
    }

    static let wakeURL = URL(string: "cairn://inbox")!

    /// Wakes (or launches) Cairn and brings it to the front so the shared link sheet is visible.
    static func wakeApp() {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(wakeURL, configuration: config, completionHandler: nil)
    }
}
