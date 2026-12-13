import XCTest
@testable import RBWM

final class SidebarStoreTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-sidebar-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testFavoriteFoldersPersistAndCanBeReordered() async throws {
        let store = SidebarStore(store: PersistenceStore(directory: directory))
        try await store.load()
        let first = directory.appendingPathComponent("first", isDirectory: true)
        let second = directory.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false)

        try await store.add(first)
        try await store.add(second)
        try await store.move(second, before: first)
        let orderedURLs = await store.urls()
        let expectedPaths = [second, first].map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        XCTAssertEqual(
            orderedURLs.map { $0.resolvingSymlinksInPath().standardizedFileURL.path },
            expectedPaths
        )

        let reloaded = SidebarStore(store: PersistenceStore(directory: directory))
        try await reloaded.load()
        let restoredURLs = await reloaded.urls()
        XCTAssertEqual(
            restoredURLs.map { $0.resolvingSymlinksInPath().standardizedFileURL.path },
            expectedPaths
        )
    }

    func testFilesCannotBeAddedToFavorites() async throws {
        let store = SidebarStore(store: PersistenceStore(directory: directory))
        try await store.load()
        let file = directory.appendingPathComponent("notes.txt")
        try Data("note".utf8).write(to: file)
        do {
            try await store.add(file)
            XCTFail("Adding a file to Favorites must be rejected.")
        } catch is SidebarStoreError {
            let urls = await store.urls()
            XCTAssertTrue(urls.isEmpty)
        }
    }
}
