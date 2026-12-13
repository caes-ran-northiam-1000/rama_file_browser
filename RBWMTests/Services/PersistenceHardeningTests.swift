import XCTest
@testable import RBWM

final class PersistenceHardeningTests: XCTestCase {
    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-persistence-hardening", isDirectory: true)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-persistence-hardening-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func backups(of name: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix(name + ".") && $0.hasSuffix(".bak") }
    }

    func testStoreRejectsPathTraversalFileNames() async throws {
        let store = PersistenceStore(directory: directory)
        do {
            try await store.save(["unsafe"], to: "../escaped.json")
            XCTFail("A persistence filename must not escape its directory.")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .invalidFileName("../escaped.json"))
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: directory.deletingLastPathComponent().appendingPathComponent("escaped.json").path
        ))
    }

    func testSavedDataAndDirectoryUsePrivatePermissions() async throws {
        let store = PersistenceStore(directory: directory)
        try await store.save(["private"], to: "private.json")

        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        let fileAttributes = try FileManager.default.attributesOfItem(
            atPath: directory.appendingPathComponent("private.json").path
        )
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertEqual((fileAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testCorruptReplacementKeepsThePreviousBackupAndAddsANewOne() async throws {
        let target = directory.appendingPathComponent("saved.json")
        let legacyBackup = target.appendingPathExtension("bak")
        try Data("new corrupt bytes".utf8).write(to: target)
        try Data("older backup".utf8).write(to: legacyBackup)

        let store = PersistenceStore(directory: directory)
        _ = try await store.loadOrDefault([String].self, from: "saved.json", default: [])

        XCTAssertEqual(try Data(contentsOf: legacyBackup), Data("older backup".utf8))
        let newBackups = try backups(of: "saved.json").filter { $0 != "saved.json.bak" }
        XCTAssertEqual(newBackups.count, 1)
        let copied = try Data(contentsOf: directory.appendingPathComponent(newBackups[0]))
        XCTAssertEqual(copied, Data("new corrupt bytes".utf8))
    }

    func testRepeatedCorruptLoadsKeepOnlyTheNewestBackups() async throws {
        let target = directory.appendingPathComponent("saved.json")
        try Data("corrupt".utf8).write(to: target)
        let store = PersistenceStore(directory: directory)
        for _ in 0..<(PersistenceStore.backupsToKeep + 3) {
            _ = try await store.loadOrDefault([String].self, from: "saved.json", default: [])
            // Timestamps have millisecond resolution; wait so each backup gets its own name.
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        let kept = try backups(of: "saved.json")
        XCTAssertLessThanOrEqual(kept.count, PersistenceStore.backupsToKeep)
        XCTAssertGreaterThanOrEqual(kept.count, 1)
    }

    func testSaveRefusesToOverwriteAFileFromANewerBuild() async throws {
        let target = directory.appendingPathComponent("future.json")
        let original = Data(#"{"schemaVersion":99,"payload":["future"]}"#.utf8)
        try original.write(to: target)

        let store = PersistenceStore(directory: directory)
        do {
            try await store.save(["overwrite"], to: "future.json")
            XCTFail("Saving over a newer-version file must be refused.")
        } catch {
            XCTAssertEqual(error as? PersistenceError, .blockedByNewerVersion("future.json"))
        }
        XCTAssertEqual(try Data(contentsOf: target), original)
    }
}
