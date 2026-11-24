import Foundation

/// Watches Cairn's library for external changes and iCloud conflicts.
/// Uses `NSMetadataQuery` for iCloud containers and FSEvents (`FolderWatcher`) for local/fixed folders.
public final class LibraryWatcher: @unchecked Sendable {
    private var query: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var folderWatcher: FolderWatcher?
    private let work = DispatchQueue(label: "com.tejaskale.cairn.librarywatcher")
    private let onChange: @Sendable () -> Void
    private let onConflicts: @Sendable ([URL]) -> Void
    private var pendingChange: DispatchWorkItem?
    private let latency: TimeInterval
    private var stopped = false

    public init(
        location: LibraryLocation,
        latency: TimeInterval = 0.3,
        onChange: @escaping @Sendable () -> Void,
        onConflicts: @escaping @Sendable ([URL]) -> Void = { _ in }
    ) {
        self.onChange = onChange
        self.onConflicts = onConflicts
        self.latency = latency

        if location.isUbiquitous {
            if Thread.isMainThread {
                startQuery()
            } else {
                DispatchQueue.main.async { [weak self] in self?.startQuery() }
            }
        } else {
            folderWatcher = FolderWatcher(url: location.url, latency: min(latency, 0.2)) { [weak self] in
                self?.scheduleChange()
            }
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
            scheduleChange()
        }
    }

    private func scheduleChange() {
        work.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.pendingChange?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.stopped else { return }
                self.onChange()
            }
            self.pendingChange = item
            self.work.asyncAfter(deadline: .now() + self.latency, execute: item)
        }
    }

    public func stop() {
        work.sync {
            stopped = true
            pendingChange?.cancel()
            pendingChange = nil
        }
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
