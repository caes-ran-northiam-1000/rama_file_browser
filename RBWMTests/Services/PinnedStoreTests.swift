import XCTest
@testable import RBWM

final class PinnedStoreTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-pins-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testPinnedFilesAndFoldersPersistAndCanBeUnpinned() async throws {
        let supportDirectory = directory.appendingPathComponent("support", isDirectory: true)
        let folder = directory.appendingPathComponent("items", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("notes.txt")
        try Data("notes".utf8).write(to: file)
        let nestedFolder = folder.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedFolder, withIntermediateDirectories: false)

        let store = PinnedStore(store: PersistenceStore(directory: supportDirectory))
        try await store.setPinned(file, isPinned: true)
        try await store.setPinned(nestedFolder, isPinned: true)

        let reloaded = PinnedStore(store: PersistenceStore(directory: supportDirectory))
        let restoredPaths = try await reloaded.pinnedURLs().map(\.standardizedFileURL.path)
        XCTAssertEqual(Set(restoredPaths), Set([file.path, nestedFolder.path]))

        try await reloaded.setPinned(file, isPinned: false)
        let remainingPaths = try await reloaded.pinnedURLs().map(\.standardizedFileURL.path)
        XCTAssertEqual(remainingPaths, [nestedFolder.path])
    }

    func testCannotPinMissingItem() async throws {
        let store = PinnedStore(store: PersistenceStore(directory: directory))
        let missingItem = directory.appendingPathComponent("missing.txt")

        do {
            try await store.setPinned(missingItem, isPinned: true)
            XCTFail("Pinning a missing item must fail.")
        } catch is PinnedStoreError {
            let pinnedURLs = try await store.pinnedURLs()
            XCTAssertTrue(pinnedURLs.isEmpty)
        }
    }
}
