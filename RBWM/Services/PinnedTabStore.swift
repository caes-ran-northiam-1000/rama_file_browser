import Foundation

struct PinnedTabLoadResult: Sendable {
    let tabs: [TabSnapshot]
    let notice: String?
}

/// Persists reusable tab snapshots independently from any one browser window.
actor PinnedTabStore {
    static let shared = PinnedTabStore()
    static let maximumPinnedTabs = 10
    private static let fileName = "pinned-tabs.json"

    private let store: PersistenceStore
    private var snapshots: [TabSnapshot] = []
    private var loadNotice: String?
    private var hasLoaded = false

    init(store: PersistenceStore = .shared) {
        self.store = store
    }

    func pinnedTabs() async throws -> PinnedTabLoadResult {
        try await load()
        let result = PinnedTabLoadResult(tabs: snapshots, notice: loadNotice)
        loadNotice = nil
        return result
    }

    @discardableResult
    func setPinned(_ snapshot: TabSnapshot, isPinned: Bool) async throws -> [TabSnapshot] {
        try await load()
        if isPinned {
            if let index = snapshots.firstIndex(where: { $0.id == snapshot.id }) {
                guard snapshots[index] != snapshot else { return snapshots }
                snapshots[index] = snapshot
            } else {
                guard snapshots.count < Self.maximumPinnedTabs else {
                    throw PinnedTabStoreError.maximumPinnedTabsReached
                }
                snapshots.append(snapshot)
            }
        } else {
            let oldCount = snapshots.count
            snapshots.removeAll { $0.id == snapshot.id }
            guard snapshots.count != oldCount else { return snapshots }
        }
        try await persist()
        return snapshots
    }

    func syncSnapshots(_ currentSnapshots: [TabSnapshot]) async throws {
        try await load()
        var didChange = false
        for snapshot in currentSnapshots {
            guard let index = snapshots.firstIndex(where: { $0.id == snapshot.id }),
                  snapshots[index] != snapshot else { continue }
            snapshots[index] = snapshot
            didChange = true
        }
        if didChange {
            try await persist()
        }
    }

    private func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(
            [TabSnapshot].self,
            from: Self.fileName,
            default: []
        )
        snapshots = Array(result.value.prefix(Self.maximumPinnedTabs))
        loadNotice = result.notice
        hasLoaded = true
        if result.value.count > Self.maximumPinnedTabs {
            loadNotice = "Only the first 10 pinned tabs were restored."
            try await persist()
        }
    }

    private func persist() async throws {
        try await store.save(snapshots, to: Self.fileName)
        NotificationCenter.default.post(name: .rbwmStorePinnedTabsChanged, object: nil)
    }
}

enum PinnedTabStoreError: Error, LocalizedError, Sendable {
    case maximumPinnedTabsReached

    var errorDescription: String? {
        "You can pin up to 10 tabs."
    }
}
