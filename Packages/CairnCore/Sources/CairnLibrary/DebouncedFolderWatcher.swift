import Foundation

/// Coalesces bursts of change signals into one call once they have been quiet for `latency` seconds.
public final class ChangeDebouncer: @unchecked Sendable {
    private let work: DispatchQueue
    private let latency: TimeInterval
    private let onChange: @Sendable () -> Void
    private var pendingChange: DispatchWorkItem?
    private var stopped = false

    public init(label: String, latency: TimeInterval, onChange: @escaping @Sendable () -> Void) {
        self.work = DispatchQueue(label: label)
        self.latency = latency
        self.onChange = onChange
    }

    /// Notes a change; `onChange` runs once the changes have stopped for `latency` seconds.
    public func signal() {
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
    }
}

/// Watches a folder via `FolderWatcher` and debounces change callbacks.
public final class DebouncedFolderWatcher: @unchecked Sendable {
    private let debouncer: ChangeDebouncer
    private var folderWatcher: FolderWatcher?

    public init(
        url: URL,
        latency: TimeInterval = 0.25,
        onChange: @escaping @Sendable () -> Void
    ) {
        let debouncer = ChangeDebouncer(
            label: "com.tejaskale.cairn.debouncedfolderwatcher",
            latency: latency,
            onChange: onChange
        )
        self.debouncer = debouncer
        // macOS coalesces FSEvents within this cap. iOS FolderWatcher listens for vnode
        // events and does not walk the tree on this interval.
        self.folderWatcher = FolderWatcher(url: url, latency: min(latency, 0.2)) {
            debouncer.signal()
        }
    }

    public func stop() {
        debouncer.stop()
        folderWatcher?.stop()
        folderWatcher = nil
    }

    deinit {
        stop()
    }
}
