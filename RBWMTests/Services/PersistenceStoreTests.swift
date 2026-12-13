import XCTest
@testable import RBWM

/// Strict and startup-safe loads, including migrations and corrupt-file recovery.
final class PersistenceStoreTests: XCTestCase {
    private struct DatedValue: Codable, Equatable, Sendable {
        let date: Date
    }
    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-persist-initial", isDirectory: true)
    private var store: PersistenceStore { PersistenceStore(directory: directory) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testMissingFileLoadsAsNil() async throws {
        let value = try await store.load([String].self, from: "missing.json")
        XCTAssertNil(value)
    }

    func testSaveThenLoadRoundTripUsesVersionedEnvelope() async throws {
        try await store.save(["alpha", "beta"], to: "list.json")
        let loaded = try await store.load([String].self, from: "list.json")
        XCTAssertEqual(loaded, ["alpha", "beta"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: directory.appendingPathComponent("list.json"))
        ) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, PersistenceStore.currentSchemaVersion)
        XCTAssertNotNil(json["payload"])
    }

    func testLegacyUnwrappedFileRemainsReadableAndMigratesOnNextSave() async throws {
        try Data(#"["legacy","items"]"#.utf8).write(to: directory.appendingPathComponent("legacy.json"))
        let value = try await store.load([String].self, from: "legacy.json")
        XCTAssertEqual(value, ["legacy", "items"])
        try await store.save(value ?? [], to: "legacy.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(contentsOf: directory.appendingPathComponent("legacy.json"))
        ) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, PersistenceStore.currentSchemaVersion)
    }

    func testLegacyISO8601DateValuesRemainReadable() async throws {
        let original = DatedValue(date: Date(timeIntervalSince1970: 1_700_000_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)
        try data.write(to: directory.appendingPathComponent("legacy-date.json"))

        let loaded = try await store.load(DatedValue.self, from: "legacy-date.json")
        XCTAssertEqual(loaded, original)
    }

    func testFutureSchemaIsLeftIntactAndFallsBackToDefault() async throws {
        let target = directory.appendingPathComponent("future.json")
        try Data(#"{"schemaVersion":99,"payload":["future"]}"#.utf8).write(to: target)
        let result = try await store.loadOrDefault([String].self, from: "future.json", default: ["safe"])
        XCTAssertEqual(result.value, ["safe"])
        XCTAssertNotNil(result.notice)
        let kept = try String(contentsOf: target, encoding: .utf8)
        XCTAssertTrue(kept.contains("\"schemaVersion\":99"))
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
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("broken.json.") && $0.hasSuffix(".bak") })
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
