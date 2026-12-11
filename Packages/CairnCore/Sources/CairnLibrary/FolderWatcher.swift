import Foundation
#if os(macOS)
import CoreServices

/// Watches a local folder tree via FSEvents and calls `onChange` on a background queue.
public final class FolderWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.tejaskale.cairn.folderwatcher")
    private let handler: Handler

    private final class Handler {
        let onChange: @Sendable () -> Void
        init(_ onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
    }

    public init(url: URL, latency: TimeInterval = 0.2, onChange: @escaping @Sendable () -> Void) {
        self.handler = Handler(onChange)
        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        let path = url.resolvingSymlinksInPath().path
        stream = FSEventStreamCreate(
            nil,
            callback,
            &ctx,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        )
        if let stream {
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    deinit { stop() }
}
#else
import Darwin

/// Watches a local folder tree and calls `onChange` on a background queue.
/// iOS has no FSEvents. Each directory and file gets a vnode source, so a change is
/// reported when the kernel posts it. A missed note is checked once more after `latency`.
/// iCloud libraries use `NSMetadataQuery` instead, and this watcher does not poll the tree.
public final class FolderWatcher: @unchecked Sendable {
    private struct Watch {
        let source: DispatchSourceFileSystemObject
        let isDirectory: Bool
    }

    private let queue = DispatchQueue(label: "com.tejaskale.cairn.folderwatcher")
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let root: URL
    private let latency: TimeInterval
    private let onChange: @Sendable () -> Void
    private var watches: [String: Watch] = [:]
    private var fingerprint: [String: String] = [:]
    private var recheckGeneration = 0
    private var stopped = false

    public init(url: URL, latency: TimeInterval = 0.2, onChange: @escaping @Sendable () -> Void) {
        self.root = url.resolvingSymlinksInPath()
        self.latency = latency
        self.onChange = onChange
        queue.setSpecific(key: queueKey, value: 1)
        queue.sync {
            fingerprint = Self.fingerprint(of: root)
            installWatchers()
        }
    }

    private func installWatchers() {
        let desired = Self.nodes(under: root)
        let stale = watches.keys.filter { desired[$0] == nil }
        for path in stale {
            watches[path]?.source.cancel()
            watches.removeValue(forKey: path)
        }
        for (path, isDirectory) in desired where watches[path] == nil {
            if let watch = makeWatch(path: path, isDirectory: isDirectory) {
                watches[path] = watch
            }
        }
    }

    private func makeWatch(path: String, isDirectory: Bool) -> Watch? {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self, weak source] in
            self?.handleEvent(path: path, isDirectory: isDirectory, flags: source?.data ?? [])
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        return Watch(source: source, isDirectory: isDirectory)
    }

    private func handleEvent(path: String, isDirectory: Bool, flags: DispatchSource.FileSystemEvent) {
        guard !stopped else { return }
        // An atomic save replaces the inode. Drop the old descriptor so the next edit is watched.
        let replaced = flags.contains(.delete) || flags.contains(.rename)
        if isDirectory || replaced {
            if replaced, let existing = watches.removeValue(forKey: path) {
                existing.source.cancel()
            }
            installWatchers()
        }
        publishIfChanged(allowRecheck: true)
    }

    /// Signals when the tree fingerprint moved. If the vnode note arrived before the write
    /// landed, one follow-up runs after `latency` instead of walking the tree on a timer.
    private func publishIfChanged(allowRecheck: Bool) {
        let next = Self.fingerprint(of: root)
        guard next != fingerprint else {
            if allowRecheck {
                scheduleRecheck()
            }
            return
        }
        recheckGeneration += 1
        fingerprint = next
        onChange()
    }

    private func scheduleRecheck() {
        recheckGeneration += 1
        let generation = recheckGeneration
        queue.asyncAfter(deadline: .now() + latency) { [weak self] in
            guard let self, !self.stopped, generation == self.recheckGeneration else { return }
            self.publishIfChanged(allowRecheck: false)
        }
    }

    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            performStop()
        } else {
            queue.sync { self.performStop() }
        }
    }

    private func performStop() {
        stopped = true
        recheckGeneration += 1
        let current = watches
        watches.removeAll()
        for watch in current.values {
            watch.source.cancel()
        }
    }

    deinit { stop() }

    private static func nodes(under root: URL) -> [String: Bool] {
        var result: [String: Bool] = [root.path: true]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return result
        }
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if values?.isDirectory == true {
                result[fileURL.path] = true
            } else if values?.isRegularFile == true {
                result[fileURL.path] = false
            }
        }
        return result
    }

    private static func fingerprint(of root: URL) -> [String: String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }
        var result: [String: String] = [:]
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let date = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = values?.fileSize ?? 0
            result[fileURL.path] = "\(date)-\(size)"
        }
        return result
    }
}
#endif
