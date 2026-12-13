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

    func testCorruptReplacementBackupDoesNotDeleteThePreviousBackupFirst() async throws {
        let target = directory.appendingPathComponent("saved.json")
        let backup = target.appendingPathExtension("bak")
        try Data("new corrupt bytes".utf8).write(to: target)
        try Data("older backup".utf8).write(to: backup)

        let store = PersistenceStore(directory: directory)
        _ = try await store.loadOrDefault([String].self, from: "saved.json", default: [])

        XCTAssertEqual(try Data(contentsOf: backup), Data("new corrupt bytes".utf8))
    }
}
