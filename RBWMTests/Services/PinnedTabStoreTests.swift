import XCTest
@testable import RBWM

@MainActor
final class PinnedTabStoreTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-pinned-tabs-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testPinnedTabsPersistAndEnforceMaximum() async throws {
        let store = PinnedTabStore(store: PersistenceStore(directory: directory))
        let snapshots = (0..<PinnedTabStore.maximumPinnedTabs).map(makeSnapshot)
        for snapshot in snapshots {
            try await store.setPinned(snapshot, isPinned: true)
        }

        do {
            try await store.setPinned(makeSnapshot(10), isPinned: true)
            XCTFail("Pinning beyond the maximum must fail.")
        } catch is PinnedTabStoreError {
            let reloaded = PinnedTabStore(store: PersistenceStore(directory: directory))
            let result = try await reloaded.pinnedTabs()
            XCTAssertEqual(result.tabs.map(\.id), snapshots.map(\.id))
        }
    }

    func testPinnedSnapshotUpdatesAndUnpins() async throws {
        let store = PinnedTabStore(store: PersistenceStore(directory: directory))
        let pinned = makeSnapshot(0)
        try await store.setPinned(pinned, isPinned: true)
        let updated = TabModel(
            location: .folder(URL(fileURLWithPath: "/tmp/updated")),
            viewMode: .list,
            id: pinned.id
        ).snapshot

        try await store.syncSnapshots([updated])
        let loaded = try await store.pinnedTabs()
        XCTAssertEqual(loaded.tabs, [updated])

        try await store.setPinned(updated, isPinned: false)
        let unpinned = try await store.pinnedTabs()
        XCTAssertTrue(unpinned.tabs.isEmpty)
    }

    private func makeSnapshot(_ index: Int) -> TabSnapshot {
        TabModel(
            location: .folder(URL(fileURLWithPath: "/tmp/pinned-\(index)")),
            viewMode: .grid
        ).snapshot
    }
}
