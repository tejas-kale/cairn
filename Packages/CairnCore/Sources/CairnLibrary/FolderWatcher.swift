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
/// Watches a local folder tree and calls `onChange` on a background queue.
/// iOS has no FSEvents, so this compares the tree on a timer. iCloud libraries use `NSMetadataQuery` instead.
public final class FolderWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.tejaskale.cairn.folderwatcher")
    private var timer: DispatchSourceTimer?
    private var fingerprint: [String: String]
    private let url: URL
    private let onChange: @Sendable () -> Void

    public init(url: URL, latency: TimeInterval = 0.2, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.onChange = onChange
        self.fingerprint = [:]
        queue.sync {
            fingerprint = Self.fingerprint(of: url)
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + latency, repeating: latency)
        timer.setEventHandler { [weak self] in
            self?.poll()
        }
        self.timer = timer
        timer.resume()
    }

    private func poll() {
        let next = Self.fingerprint(of: url)
        guard next != fingerprint else { return }
        fingerprint = next
        onChange()
    }

    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    deinit { timer?.cancel() }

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
