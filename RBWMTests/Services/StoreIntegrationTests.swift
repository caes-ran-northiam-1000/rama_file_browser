import XCTest
@testable import RBWM

/// Recents reload what was saved (brief §8.10, review item 14).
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
}
