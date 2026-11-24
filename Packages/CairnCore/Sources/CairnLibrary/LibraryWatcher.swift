import Foundation

/// Watches Cairn's library for external changes and iCloud conflicts.
/// Uses `NSMetadataQuery` for iCloud containers and FSEvents (`DebouncedFolderWatcher`) for local/fixed folders.
public final class LibraryWatcher: @unchecked Sendable {
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var folderWatcher: DebouncedFolderWatcher?
    private var queryDebouncer: ChangeDebouncer?
    private let work = DispatchQueue(label: "com.tejaskale.cairn.librarywatcher")
    private let onConflicts: @Sendable ([URL]) -> Void
    private var stopped = false

    public init(
        location: LibraryLocation,
        latency: TimeInterval = 0.3,
        onChange: @escaping @Sendable () -> Void,
        onConflicts: @escaping @Sendable ([URL]) -> Void = { _ in }
    ) {
        self.onConflicts = onConflicts

        if location.isUbiquitous {
            queryDebouncer = ChangeDebouncer(
                label: "com.tejaskale.cairn.librarywatcher.query",
                latency: latency,
                onChange: onChange
            )
            if Thread.isMainThread {
                startQuery()
            } else {
                DispatchQueue.main.async { [weak self] in self?.startQuery() }
            }
        } else {
            folderWatcher = DebouncedFolderWatcher(url: location.url, latency: latency, onChange: onChange)
        }
    }

    private func startQuery() {
        guard !stopped else { return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        q.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in
            self?.handle(q, items: nil)
        })
        observers.append(nc.addObserver(forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let changed = [NSMetadataQueryUpdateAddedItemsKey, NSMetadataQueryUpdateChangedItemsKey]
                .flatMap { (info[$0] as? [NSMetadataItem]) ?? [] }
            self?.handle(q, items: changed)
        })
        query = q
        q.start()
    }

    private func handle(_ q: NSMetadataQuery, items: [NSMetadataItem]?) {
        q.disableUpdates()
        let list = items ?? (q.results as? [NSMetadataItem] ?? [])
        var toDownload: [URL] = []
        var conflicted: [URL] = []
        var relevantChange = (items == nil)

        for item in list {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            if url.pathComponents.contains(where: { $0.hasPrefix(".") }) { continue }
            let ext = url.pathExtension.lowercased()
            guard ext == "md" || ext == "yaml" else { continue }
            relevantChange = true

            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            if status == NSMetadataUbiquitousItemDownloadingStatusNotDownloaded {
                toDownload.append(url)
            }
            if (item.value(forAttribute: NSMetadataUbiquitousItemHasUnresolvedConflictsKey) as? Bool) == true {
                conflicted.append(url)
            }
        }
        q.enableUpdates()

        if !toDownload.isEmpty || !conflicted.isEmpty {
            work.async { [onConflicts] in
                for url in toDownload {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                }
                if !conflicted.isEmpty {
                    onConflicts(conflicted)
                }
            }
        }
        if relevantChange {
            queryDebouncer?.signal()
        }
    }

    public func stop() {
        stopped = true
        queryDebouncer?.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let q = query {
            if Thread.isMainThread { q.stop() }
            else { DispatchQueue.main.async { q.stop() } }
        }
        query = nil
        folderWatcher?.stop()
        folderWatcher = nil
    }

    deinit { stop() }
}
