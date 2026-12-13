import Foundation

/// Recent files and folders, last 30, de-duplicated (brief §8.10). Also holds the
/// bookmark helpers that Collections uses.
actor RecentsStore {
    static let shared = RecentsStore(store: PersistenceStore.shared)
    static let limit = 30
    private static let fileName = "recents.json"

    private(set) var refs: [FileRef] = []
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    /// Never fails on corrupt data. Starts empty and sets `notice` instead.
    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault([FileRef].self, from: Self.fileName, default: [])
        refs = result.value
        notice = result.notice
        hasLoaded = true
    }

    /// Returns live recent URLs, pruning stale references and refreshing stale bookmarks.
    func resolvedURLs() async throws -> [URL] {
        try await load()
        var liveRefs: [FileRef] = []
        var urls: [URL] = []
        for ref in refs {
            guard let resolved = Self.resolve(ref) else { continue }
            urls.append(resolved.url)
            liveRefs.append(resolved.refreshed ?? ref)
        }
        if liveRefs != refs {
            refs = liveRefs
            try await store.save(refs, to: Self.fileName)
            NotificationCenter.default.post(name: .rbwmStoreRecentsChanged, object: nil)
        }
        return urls
    }

    /// Moves the URL to the front of the list and trims to the limit.
    func record(_ url: URL) async throws {
        try await load()
        let ref = try Self.makeRef(for: url)
        refs.removeAll { $0.lastKnownPath == ref.lastKnownPath }
        refs.insert(ref, at: 0)
        if refs.count > Self.limit { refs.removeLast(refs.count - Self.limit) }
        try await store.save(refs, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStoreRecentsChanged, object: nil)
    }

    // MARK: Bookmark helpers (shared with CollectionsStore)

    static func makeRef(for url: URL) throws -> FileRef {
        let bookmark = try url.bookmarkData(options: .suitableForBookmarkFile)
        return FileRef(bookmark: bookmark, lastKnownPath: url.path)
    }

    /// Resolves a ref. A stale bookmark is refreshed in place. Returns nil if it can't be resolved.
    static func resolve(_ ref: FileRef) -> (url: URL, refreshed: FileRef?)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: ref.bookmark, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil  // a ref that no longer resolves is dropped by the caller (brief §8.10)
        }
        guard stale, let fresh = try? makeRef(for: url) else { return (url, nil) }
        return (url, fresh)
    }
}
