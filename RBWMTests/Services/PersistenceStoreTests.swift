import XCTest
@testable import RBWM

/// Strict and startup-safe loads, including corrupt-file recovery (brief §14, patch 1).
final class PersistenceStoreTests: XCTestCase {

    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-persist-initial", isDirectory: true)
    private var store: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)  // best-effort cleanup of a temp folder
    }

    func testMissingFileLoadsAsNil() async throws {
        let value = try await store.load([String].self, from: "missing.json")
        XCTAssertNil(value)
    }

    func testSaveThenLoadRoundTrip() async throws {
        try await store.save(["alpha", "beta"], to: "list.json")
        let loaded = try await store.load([String].self, from: "list.json")
        XCTAssertEqual(loaded, ["alpha", "beta"])
    }

    func testMissingFileUsesDefaultWithoutNotice() async throws {
        let result = try await store.loadOrDefault([String].self, from: "missing.json", default: ["fallback"])
        XCTAssertEqual(result.value, ["fallback"])
        XCTAssertNil(result.notice)
    }

    func testCorruptFileFallsBackToDefaultWithNotice() async throws {
        let target = directory.appendingPathComponent("broken.json")
        try Data("{ not json".utf8).write(to: target)

        let result = try await store.loadOrDefault([String].self, from: "broken.json", default: [])
        XCTAssertEqual(result.value, [])
        XCTAssertNotNil(result.notice)
    }

    func testCorruptFileIsBackedUp() async throws {
        let target = directory.appendingPathComponent("broken.json")
        try Data("{ not json".utf8).write(to: target)

        _ = try await store.loadOrDefault([String].self, from: "broken.json", default: [])
        let backup = directory.appendingPathComponent("broken.json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
    }

    func testStrictLoadThrowsOnCorruptFile() async throws {
        let target = directory.appendingPathComponent("broken.json")
        try Data("{ not json".utf8).write(to: target)

        do {
            _ = try await store.load([String].self, from: "broken.json")
            XCTFail("Expected decodeFailed")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .decodeFailed("broken.json"))
        }
    }
}
