import Foundation
import CairnLibrary

/// Watches a folder via FSEvents (`FolderWatcher`) and debounces change callbacks.
public final class DebouncedFolderWatcher: @unchecked Sendable {
    private let work = DispatchQueue(label: "com.tejaskale.cairn.piecefolderwatcher")
    private let onChange: @Sendable () -> Void
    private let latency: TimeInterval
    private var folderWatcher: FolderWatcher?
    private var pendingChange: DispatchWorkItem?
    private var stopped = false

    public init(
        url: URL,
        latency: TimeInterval = 0.25,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.latency = latency
        self.onChange = onChange
        self.folderWatcher = FolderWatcher(url: url, latency: min(latency, 0.2)) { [weak self] in
            self?.scheduleChange()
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
        folderWatcher?.stop()
        folderWatcher = nil
    }

    deinit {
        stop()
    }
}

public typealias ClippingsWatcher = DebouncedFolderWatcher
public typealias DeepwellWatcher = DebouncedFolderWatcher
