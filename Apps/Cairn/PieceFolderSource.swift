import Foundation
import Observation
import CairnModel
import CairnLibrary

/// One folder Cairn reads pieces from (Clippings or Deepwell's library, spec §8): its bookmark,
/// security-scoped access, watcher, latest pieces and status message.
@Observable
@MainActor
final class PieceFolderSource {
    /// How one source reads its folder and words its problems.
    struct Kind {
        let bookmarkKey: FolderBookmarkKey
        let read: @Sendable (URL, SiteLists) throws -> [Piece]
        let noPermissionMessage: String
        let readFailurePrefix: String
    }

    private(set) var folderURL: URL?
    private(set) var isUsingCustomBookmark = false
    private(set) var statusMessage: String?
    private(set) var pieces: [Piece] = []

    @ObservationIgnored private let kind: Kind
    @ObservationIgnored private let bookmarkStore: BookmarkStore
    @ObservationIgnored private let siteLists: @MainActor () -> SiteLists
    @ObservationIgnored private let onPiecesChange: @MainActor () -> Void
    @ObservationIgnored private var watcher: DebouncedFolderWatcher?
    @ObservationIgnored private var access: SecurityScopedAccess?
    @ObservationIgnored private var watchedURL: URL?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?

    init(
        kind: Kind,
        bookmarkStore: BookmarkStore,
        siteLists: @escaping @MainActor () -> SiteLists,
        onPiecesChange: @escaping @MainActor () -> Void
    ) {
        self.kind = kind
        self.bookmarkStore = bookmarkStore
        self.siteLists = siteLists
        self.onPiecesChange = onPiecesChange
        let resolved = bookmarkStore.resolve(kind.bookmarkKey)
        self.folderURL = resolved?.url
        self.isUsingCustomBookmark = resolved?.isCustomBookmark ?? false
    }

    /// Resolves the folder, watches it, and reads its pieces again.
    func load() {
        reloadTask?.cancel()
        guard let resolved = bookmarkStore.resolve(kind.bookmarkKey) else {
            stopWatching()
            folderURL = nil
            isUsingCustomBookmark = false
            statusMessage = nil
            setPieces([])
            return
        }
        folderURL = resolved.url
        isUsingCustomBookmark = resolved.isCustomBookmark

        if watchedURL != resolved.url {
            stopWatching()
            access = resolved.startAccessing()
            watchedURL = resolved.url
            watcher = DebouncedFolderWatcher(url: resolved.url) { [weak self] in
                Task { @MainActor in self?.load() }
            }
        }

        let siteLists = siteLists()
        let read = kind.read
        reloadTask = Task { @MainActor [weak self] in
            let result: Result<[Piece], Error> = await Task.detached {
                Result { try read(resolved.url, siteLists) }
            }.value
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let loaded):
                self.statusMessage = nil
                self.setPieces(loaded)
            case .failure(let error as CocoaError) where error.code == .fileReadNoPermission:
                self.statusMessage = self.kind.noPermissionMessage
                self.setPieces([])
            case .failure(let error as CocoaError) where error.code == .fileReadNoSuchFile:
                self.statusMessage = "Folder not found: \(resolved.url.path)"
                self.setPieces([])
            case .failure(let error):
                self.statusMessage = "\(self.kind.readFailurePrefix): \(error.localizedDescription)"
                self.setPieces([])
            }
        }
    }

    /// Saves the owner's chosen folder as a security-scoped bookmark and reads it.
    func setFolder(_ url: URL) {
        let tempAccess = url.startAccessingSecurityScopedResource()
        defer {
            if tempAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            try bookmarkStore.saveBookmark(for: url, key: kind.bookmarkKey)
            stopWatching()
            load()
        } catch {
            statusMessage = "Could not save folder permission: \(error.localizedDescription)"
        }
    }

    /// Forgets the chosen folder, going back to the default folder if there is one.
    func clearFolder() {
        bookmarkStore.clearBookmark(for: kind.bookmarkKey)
        stopWatching()
        load()
    }

    private func setPieces(_ newPieces: [Piece]) {
        pieces = newPieces
        onPiecesChange()
    }

    private func stopWatching() {
        watcher?.stop()
        watcher = nil
        access?.stop()
        access = nil
        watchedURL = nil
    }
}
