import Foundation

/// Starred items (any kind) and Pinned folders (brief §8.10, D11).
actor CollectionsStore {
    static let shared = CollectionsStore(store: PersistenceStore.shared)
    private static let fileName = "collections.json"

    struct Collections: Codable, Sendable {
        var starred: [FileRef] = []
        var pinned: [FileRef] = []
    }

    private(set) var collections = Collections()
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    /// Loads defaults safely and removes references that no longer resolve.
    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(Collections.self, from: Self.fileName, default: Collections())
        collections = result.value
        notice = result.notice
        collections.starred = collections.starred.compactMap { Self.live($0) }
        collections.pinned = collections.pinned.compactMap { Self.live($0) }
        hasLoaded = true
    }

    /// Returns currently resolvable collection URLs and persists refreshed bookmarks.
    func resolvedURLs(starred: Bool) async throws -> [URL] {
        try await load()
        let source = starred ? collections.starred : collections.pinned
        var retained: [FileRef] = []
        var urls: [URL] = []
        for ref in source {
            guard let resolved = Self.liveResolution(ref) else { continue }
            urls.append(resolved.url)
            let bookmark = resolved.refreshed?.bookmark ?? ref.bookmark
            retained.append(FileRef(
                id: ref.id,
                bookmark: bookmark,
                lastKnownPath: Self.pathKey(resolved.url)
            ))
        }
        if starred {
            collections.starred = retained
        } else {
            collections.pinned = retained
        }
        try await save()
        return urls
    }

    func star(_ url: URL) async throws {
        try await load()
        let path = Self.pathKey(url)
        guard !collections.starred.contains(where: { Self.matches($0, path: path) }) else { return }
        collections.starred.append(try RecentsStore.makeRef(for: url))
        try await save()
    }

    func unstar(_ url: URL) async throws {
        try await load()
        let path = Self.pathKey(url)
        collections.starred.removeAll { Self.matches($0, path: path) }
        try await save()
    }

    func isStarred(_ url: URL) -> Bool {
        let path = Self.pathKey(url)
        return collections.starred.contains { Self.matches($0, path: path) }
    }

    func pin(_ folder: URL) async throws {
        try await load()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CollectionsStoreError.foldersOnly
        }
        let path = Self.pathKey(folder)
        guard !collections.pinned.contains(where: { Self.matches($0, path: path) }) else { return }
        collections.pinned.append(try RecentsStore.makeRef(for: folder))
        try await save()
    }

    func unpin(_ folder: URL) async throws {
        try await load()
        let path = Self.pathKey(folder)
        collections.pinned.removeAll { Self.matches($0, path: path) }
        try await save()
    }

    func isPinned(_ folder: URL) -> Bool {
        let path = Self.pathKey(folder)
        return collections.pinned.contains { Self.matches($0, path: path) }
    }

    private static func live(_ ref: FileRef) -> FileRef? {
        guard let resolved = RecentsStore.resolve(ref) else { return nil }
        let bookmark = resolved.refreshed?.bookmark ?? ref.bookmark
        return FileRef(id: ref.id, bookmark: bookmark, lastKnownPath: pathKey(resolved.url))
    }

    private static func pathKey(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func matches(_ ref: FileRef, path: String) -> Bool {
        if pathKey(URL(fileURLWithPath: ref.lastKnownPath)) == path { return true }
        guard let resolved = RecentsStore.resolve(ref) else { return false }
        return pathKey(resolved.url) == path
    }

    private static func liveResolution(_ ref: FileRef) -> (url: URL, refreshed: FileRef?)? {
        RecentsStore.resolve(ref)
    }

    private func save() async throws {
        try await store.save(collections, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStoreCollectionsChanged, object: nil)
    }
}

enum CollectionsStoreError: Error, LocalizedError, Sendable {
    case foldersOnly

    var errorDescription: String? {
        "Only folders can be pinned."
    }
}
