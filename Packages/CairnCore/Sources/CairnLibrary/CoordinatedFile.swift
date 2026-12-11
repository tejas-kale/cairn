import Foundation

/// File-coordinated reads and writes (`NSFileCoordinator`) so iCloud and external editors never observe partial writes.
public enum CoordinatedFile {
    private static func coordinate(_ run: (inout NSError?) -> Void) throws {
        var error: NSError?
        run(&error)
        if let error { throw error }
    }

    public static func write(_ text: String, to url: URL) throws {
        try write(Data(text.utf8), to: url)
    }

    public static func write(_ data: Data, to url: URL) throws {
        var inner: Error?
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in
                do { try data.write(to: u, options: .atomic) } catch { inner = error }
            }
        }
        if let inner { throw inner }
    }

    public static func read(_ url: URL) throws -> Data {
        var out: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &err) { u in
                out = Result { try Data(contentsOf: u) }
            }
        }
        return try out.get()
    }

    public static func readString(_ url: URL) throws -> String {
        guard let s = String(data: try read(url), encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return s
    }

    @discardableResult
    public static func update(_ url: URL, _ transform: (String) throws -> String?) throws -> String? {
        var out: Result<String?, Error> = .success(nil)
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &err) { u in
                out = Result {
                    guard let text = String(data: try Data(contentsOf: u), encoding: .utf8) else {
                        throw CocoaError(.fileReadInapplicableStringEncoding)
                    }
                    let new = try transform(text)
                    if let new, new != text {
                        try Data(new.utf8).write(to: u, options: .atomic)
                    }
                    return new
                }
            }
        }
        return try out.get()
    }

    public static func copy(_ source: URL, to destination: URL, fileManager fm: FileManager = .default) throws {
        var inner: Error?
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(
                readingItemAt: source, options: [],
                writingItemAt: destination, options: .forReplacing,
                error: &err
            ) { src, dst in
                do {
                    let tmp = dst.deletingLastPathComponent()
                        .appendingPathComponent(".\(dst.lastPathComponent).cairn-partial-\(UUID().uuidString.prefix(8))")
                    try? fm.removeItem(at: tmp)
                    try fm.copyItem(at: src, to: tmp)
                    do { try fm.moveItem(at: tmp, to: dst) } catch { try? fm.removeItem(at: tmp); throw error }
                } catch { inner = error }
            }
        }
        if let inner { throw inner }
    }

    public static func coordinateWriting(_ url: URL, _ body: (URL) throws -> Void) throws {
        var inner: Error?
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &err) { u in
                do { try body(u) } catch { inner = error }
            }
        }
        if let inner { throw inner }
    }

    public static func move(_ source: URL, to destination: URL, fileManager fm: FileManager = .default) throws {
        var inner: Error?
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(
                writingItemAt: source, options: .forMoving,
                writingItemAt: destination, options: .forReplacing,
                error: &err
            ) { src, dst in
                do { try fm.moveItem(at: src, to: dst) } catch { inner = error }
            }
        }
        if let inner { throw inner }
    }

    @discardableResult
    public static func trash(_ url: URL, fileManager fm: FileManager = .default) throws -> URL? {
        var inner: Error?
        var trashedURL: NSURL?
        try coordinate { err in
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &err) { u in
                do {
                    try fm.trashItem(at: u, resultingItemURL: &trashedURL)
                } catch let error as NSError where volumeHasNoTrash(error) {
                    do {
                        trashedURL = try moveAsideWhenVolumeHasNoTrash(u, fileManager: fm) as NSURL
                    } catch {
                        inner = error
                    }
                } catch {
                    inner = error
                }
            }
        }
        if let inner { throw inner }
        return trashedURL as URL?
    }

    /// `NSFeatureUnsupportedError` (3328) when the volume has no Trash, as on the iOS Simulator.
    private static func volumeHasNoTrash(_ error: NSError) -> Bool {
        error.domain == NSCocoaErrorDomain
            && error.code == 3328
            && error.localizedDescription.lowercased().contains("trash")
    }

    /// Keeps the file recoverable for undo when `trashItem` cannot run. The Mac path still uses Trash.
    private static func moveAsideWhenVolumeHasNoTrash(_ url: URL, fileManager fm: FileManager) throws -> URL {
        let directory = fm.temporaryDirectory.appendingPathComponent("CairnTrash", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try fm.moveItem(at: url, to: destination)
        return destination
    }
}
