import Foundation

/// Persists user-added favorite folders in sidebar.json. Built-in locations are not stored here.
actor SidebarStore {
    static let shared = SidebarStore(store: PersistenceStore.shared)
    private static let fileName = "sidebar.json"

    private struct SidebarData: Codable, Sendable {
        var version = 1
        var favorites: [FileRef] = []
    }

    private let store: PersistenceStore
    private var favorites: [FileRef] = []
    private var hasLoaded = false

    init(store: PersistenceStore = PersistenceStore.shared) {
        self.store = store
    }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(SidebarData.self, from: Self.fileName, default: SidebarData())
        guard result.value.version == 1 else {
            favorites = []
            hasLoaded = true
            return
        }
        favorites = result.value.favorites.compactMap { ref in
            guard let resolved = Self.resolve(ref) else { return nil }
            return resolved.refreshed ?? ref
        }
        hasLoaded = true
        try await save()
    }

    func urls() -> [URL] {
        favorites.compactMap { Self.resolve($0)?.url }
    }

    @discardableResult
    func add(_ folder: URL) async throws -> Bool {
        try await load()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw SidebarStoreError.foldersOnly
        }
        let path = folder.standardizedFileURL.path
        guard !favorites.contains(where: { Self.matches($0, folder) }) else { return false }
        favorites.append(try RecentsStore.makeRef(for: folder))
        try await save()
        return true
    }

    @discardableResult
    func remove(_ folder: URL) async throws -> Bool {
        try await load()
        let path = folder.standardizedFileURL.path
        let previousCount = favorites.count
        favorites.removeAll { Self.matches($0, folder) }
        guard favorites.count != previousCount else { return false }
        try await save()
        return true
    }

    func move(_ source: URL, before destination: URL) async throws {
        try await load()
        let sourcePath = source.standardizedFileURL.path
        let destinationPath = destination.standardizedFileURL.path
        guard sourcePath != destinationPath,
              let sourceIndex = favorites.firstIndex(where: { Self.matches($0, source) }),
              let destinationIndex = favorites.firstIndex(where: { Self.matches($0, destination) }) else { return }
        let item = favorites.remove(at: sourceIndex)
        let adjustedIndex = sourceIndex < destinationIndex ? destinationIndex - 1 : destinationIndex
        favorites.insert(item, at: adjustedIndex)
        try await save()
    }

    private func save() async throws {
        try await store.save(SidebarData(favorites: favorites), to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStoreSidebarFavoritesChanged, object: nil)
    }

    private static func matches(_ ref: FileRef, _ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return ref.lastKnownPath == path
            || resolve(ref)?.url.standardizedFileURL.path == path
    }

    private static func resolve(_ ref: FileRef) -> (url: URL, refreshed: FileRef?)? {
        guard let resolved = RecentsStore.resolve(ref) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return resolved
    }
}

enum SidebarStoreError: Error, LocalizedError, Sendable {
    case foldersOnly

    var errorDescription: String? {
        "Only folders can be added to Favorites."
    }
}
