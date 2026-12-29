import Foundation

/// Persists pinned files and folders, grouped by their containing folder in the browser.
actor PinnedStore {
    static let shared = PinnedStore()
    private static let fileName = "pinned-items.json"

    private let store: PersistenceStore
    private var refs: [FileRef] = []
    private var hasLoaded = false

    init(store: PersistenceStore = .shared) {
        self.store = store
    }

    func pinnedURLs() async throws -> [URL] {
        try await load()
        var liveRefs: [FileRef] = []
        var urls: [URL] = []
        for ref in refs {
            guard let resolved = RecentsStore.resolve(ref),
                  FileManager.default.fileExists(atPath: resolved.url.path) else { continue }
            urls.append(resolved.url.standardizedFileURL)
            liveRefs.append(resolved.refreshed ?? ref)
        }
        if liveRefs != refs {
            refs = liveRefs
            try await persist()
        }
        return urls
    }

    func setPinned(_ url: URL, isPinned: Bool) async throws {
        try await load()
        let path = url.standardizedFileURL.path
        let existingURLs = try await pinnedURLs()

        if isPinned {
            guard !existingURLs.contains(where: { $0.standardizedFileURL.path == path }) else { return }
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw PinnedStoreError.itemUnavailable
            }
            refs.append(try RecentsStore.makeRef(for: url))
        } else {
            let oldCount = refs.count
            refs.removeAll {
                $0.lastKnownPath == path ||
                    RecentsStore.resolve($0)?.url.standardizedFileURL.path == path
            }
            guard refs.count != oldCount else { return }
        }
        try await persist()
    }

    private func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault([FileRef].self, from: Self.fileName, default: [])
        refs = result.value
        hasLoaded = true
    }

    private func persist() async throws {
        try await store.save(refs, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStorePinnedItemsChanged, object: nil)
    }
}

enum PinnedStoreError: Error, LocalizedError, Sendable {
    case itemUnavailable

    var errorDescription: String? {
        "The item is no longer available to pin."
    }
}
