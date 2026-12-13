import XCTest
@testable import RBWM

/// Collections drop dead entries on load; Recents reload what was saved (brief §8.10, review item 14).
final class StoreIntegrationTests: XCTestCase {

    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-integration-initial", isDirectory: true)
    private var store: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-integration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)  // best-effort cleanup of a temp folder
    }

    func testRecentsReloadAfterNewInstance() async throws {
        let file = directory.appendingPathComponent("kept.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)

        let first = RecentsStore(store: store)
        try await first.load()
        try await first.record(file)

        let second = RecentsStore(store: store)
        try await second.load()
        let paths = await second.refs.map(\.lastKnownPath)
        XCTAssertEqual(paths, [file.path])
    }

    func testCollectionMutationLoadsPreviouslySavedItems() async throws {
        let firstFile = directory.appendingPathComponent("first.txt")
        let secondFile = directory.appendingPathComponent("second.txt")
        try "one".write(to: firstFile, atomically: true, encoding: .utf8)
        try "two".write(to: secondFile, atomically: true, encoding: .utf8)

        let first = CollectionsStore(store: store)
        try await first.star(firstFile)

        let second = CollectionsStore(store: store)
        try await second.star(secondFile)
        let urls = try await second.resolvedURLs(starred: true)

        XCTAssertEqual(Set(urls.map(\.lastPathComponent)), Set(["first.txt", "second.txt"]))
    }

    func testStarUsesCanonicalPathForSymlinkAliases() async throws {
        let file = directory.appendingPathComponent("original.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let alias = directory.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)

        let collections = CollectionsStore(store: store)
        try await collections.star(file)
        try await collections.star(alias)

        let urls = try await collections.resolvedURLs(starred: true)
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.resolvingSymlinksInPath().standardizedFileURL.path,
                       file.resolvingSymlinksInPath().standardizedFileURL.path)

        try await collections.unstar(alias)
        let remaining = await collections.collections.starred
        XCTAssertTrue(remaining.isEmpty)
    }

    func testStarredDropsItemsThatNoLongerExist() async throws {
        let file = directory.appendingPathComponent("star-me.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)

        let first = CollectionsStore(store: store)
        try await first.load()
        try await first.star(file)
        try FileManager.default.removeItem(at: file)

        let second = CollectionsStore(store: store)
        try await second.load()
        let starred = await second.collections.starred
        XCTAssertTrue(starred.isEmpty)
    }
}
