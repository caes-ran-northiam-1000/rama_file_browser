import Foundation

/// Starred items (any kind) and Pinned folders (brief §8.10, D11).
actor CollectionsStore {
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
            retained.append(resolved.refreshed ?? ref)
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
        let ref = try RecentsStore.makeRef(for: url)
        guard !collections.starred.contains(where: { $0.lastKnownPath == ref.lastKnownPath }) else { return }
        collections.starred.append(ref)
        try await save()
    }

    func unstar(_ url: URL) async throws {
        try await load()
        collections.starred.removeAll { $0.lastKnownPath == url.path }
        try await save()
    }

    func isStarred(_ url: URL) -> Bool {
        collections.starred.contains { $0.lastKnownPath == url.path }
    }

    func pin(_ folder: URL) async throws {
        try await load()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CollectionsStoreError.foldersOnly
        }
        let ref = try RecentsStore.makeRef(for: folder)
        guard !collections.pinned.contains(where: { $0.lastKnownPath == ref.lastKnownPath }) else { return }
        collections.pinned.append(ref)
        try await save()
    }

    func unpin(_ folder: URL) async throws {
        try await load()
        collections.pinned.removeAll { $0.lastKnownPath == folder.path }
        try await save()
    }

    func isPinned(_ folder: URL) -> Bool {
        collections.pinned.contains { $0.lastKnownPath == folder.path }
    }

    private static func live(_ ref: FileRef) -> FileRef? {
        guard let resolved = RecentsStore.resolve(ref) else { return nil }
        return resolved.refreshed ?? ref
    }

    private static func liveResolution(_ ref: FileRef) -> (url: URL, refreshed: FileRef?)? {
        RecentsStore.resolve(ref)
    }

    private func save() async throws {
        try await store.save(collections, to: Self.fileName)
    }
}

enum CollectionsStoreError: Error, LocalizedError, Sendable {
    case foldersOnly

    var errorDescription: String? {
        "Only folders can be pinned."
    }
}
