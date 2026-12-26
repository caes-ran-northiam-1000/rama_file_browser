import XCTest
@testable import RBWM

final class WorkspaceStoreTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-workspaces-initial", isDirectory: true)
    private var store: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-workspaces-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func workspace(_ name: String, tabName: String = "Home") -> BrowserWorkspace {
        let tab = TabSnapshot(
            location: .folder(URL(fileURLWithPath: "/tmp/\(tabName)")),
            viewMode: .grid,
            sortKey: .name,
            sortAscending: true,
            backStack: [],
            forwardStack: [],
            selection: [],
            scrollAnchor: nil,
            filters: FilterSet()
        )
        return BrowserWorkspace(
            id: UUID(),
            name: name,
            updatedAt: Date(),
            tabs: [tab],
            selectedTabID: tab.id,
            showSidebar: true,
            showPathBar: true,
            showToolbar: true,
            showHidden: false,
            cardSize: .medium,
            cornerStyle: .medium
        )
    }

    func testSaveWithSameNameUpdatesWorkspaceAndPreservesID() async throws {
        let workspaces = WorkspaceStore(store: store)
        let original = workspace("Research", tabName: "first")
        try await workspaces.save(original)
        try await workspaces.save(workspace(" research ", tabName: "second"))

        let saved = await workspaces.workspaces
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].id, original.id)
        XCTAssertEqual(saved[0].name, "research")
        XCTAssertEqual(saved[0].tabs[0].location, .folder(URL(fileURLWithPath: "/tmp/second")))
    }

    func testWorkspaceLibraryIsBounded() async throws {
        let workspaces = WorkspaceStore(store: store)
        for index in 0..<WorkspaceStore.limit {
            try await workspaces.save(workspace("Workspace \(index)"))
        }
        do {
            try await workspaces.save(workspace("Overflow"))
            XCTFail("A new workspace should be rejected at the configured limit.")
        } catch let error as WorkspaceStoreError {
            XCTAssertEqual(error, .limitReached)
        }
        let saved = await workspaces.workspaces
        XCTAssertEqual(saved.count, WorkspaceStore.limit)
    }

    func testDeletePersistsAcrossStoreInstances() async throws {
        let first = WorkspaceStore(store: store)
        let item = workspace("Daily")
        try await first.save(item)
        try await first.delete(item.id)

        let restored = WorkspaceStore(store: store)
        try await restored.load()
        let saved = await restored.workspaces
        XCTAssertTrue(saved.isEmpty)
    }

    func testRejectsEmptyNamesAndEmptyTabCollections() async throws {
        let workspaces = WorkspaceStore(store: store)
        do {
            try await workspaces.save(workspace("   "))
            XCTFail("Empty names must be rejected.")
        } catch let error as WorkspaceStoreError {
            XCTAssertEqual(error, .invalidName)
        }
        var empty = workspace("Empty")
        empty = BrowserWorkspace(
            id: empty.id,
            name: empty.name,
            updatedAt: empty.updatedAt,
            tabs: [],
            selectedTabID: empty.selectedTabID,
            showSidebar: empty.showSidebar,
            showPathBar: empty.showPathBar,
            showToolbar: empty.showToolbar,
            showHidden: empty.showHidden,
            cardSize: empty.cardSize,
            cornerStyle: empty.cornerStyle
        )
        do {
            try await workspaces.save(empty)
            XCTFail("Workspaces without tabs must be rejected.")
        } catch let error as WorkspaceStoreError {
            XCTAssertEqual(error, .emptyWorkspace)
        }
    }
}
