import AppKit
import CairnMetadata
import UniformTypeIdentifiers

/// "Share › Cairn" from Safari and other macOS apps.
/// Enqueues the shared HTTP(S) URL into the app-group inbox, wakes Cairn, and closes immediately.
final class ShareViewController: NSViewController {
    override func loadView() {
        view = NSView(frame: .zero)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }

        Task { @MainActor in
            do {
                guard let url = await extractSharedURL(from: providers) else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                try ShareInbox(directory: SharedConfig.inboxDirectory).enqueue(url)
                SharedConfig.wakeApp()
                extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            } catch {
                extensionContext?.cancelRequest(withError: error)
            }
        }
    }

    private func extractSharedURL(from providers: [NSItemProvider]) async -> URL? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let item = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier),
               let url = extractHTTPURL(fromLoadedItem: item) {
                return url
            }
        }

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            if let item = try? await provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier),
               let url = extractHTTPURL(fromPropertyListItem: item) {
                return url
            }
        }

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier),
               let text = item as? String,
               let url = ShareInbox.firstHTTPURL(in: text) {
                return url
            }
        }

        return nil
    }

    private func extractHTTPURL(fromLoadedItem item: Any?) -> URL? {
        if let url = item as? URL, ShareInbox.isHTTPURL(url) {
            return url
        }
        if let data = item as? Data,
           let url = URL(dataRepresentation: data, relativeTo: nil),
           ShareInbox.isHTTPURL(url) {
            return url
        }
        if let text = item as? String {
            return LinkResolver.parseHTTPURL(from: text) ?? ShareInbox.firstHTTPURL(in: text)
        }
        return nil
    }

    private func extractHTTPURL(fromPropertyListItem item: Any?) -> URL? {
        guard let dict = item as? [AnyHashable: Any] else {
            return extractHTTPURL(fromLoadedItem: item)
        }
        if let jsResults = dict[NSExtensionJavaScriptPreprocessingResultsKey] as? [AnyHashable: Any] {
            for key in ["url", "URL", "href"] {
                if let url = extractHTTPURL(fromLoadedItem: jsResults[key]) {
                    return url
                }
            }
        }
        for value in dict.values {
            if let url = extractHTTPURL(fromLoadedItem: value) {
                return url
            }
        }
        return nil
    }
}
