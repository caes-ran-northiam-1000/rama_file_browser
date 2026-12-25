import XCTest
@testable import RBWM

final class DirectoryWatcherTests: XCTestCase {
    func testWatcherDeliversDirectoryChangesAndStopsAfterCancellation() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-watcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let watcher = DirectoryWatcher()
        let changed = expectation(description: "directory change delivered")
        watcher.start(watching: root) {
            changed.fulfill()
        }

        // Wait for the asynchronous descriptor setup before mutating the directory.
        Thread.sleep(forTimeInterval: 0.15)
        try Data("one".utf8).write(to: root.appendingPathComponent("first.txt"))
        wait(for: [changed], timeout: 5)

        watcher.stop()
        let unexpectedChange = expectation(description: "no callback after stop")
        unexpectedChange.isInverted = true
        try Data("two".utf8).write(to: root.appendingPathComponent("second.txt"))
        wait(for: [unexpectedChange], timeout: 0.6)
    }
    func testFingerprintSkipsFoldersAbovePollingLimit() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-fingerprint-limit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for index in 0...DirectoryFingerprint.entryLimit {
            let file = root.appendingPathComponent("item-\(index).txt")
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))
        }

        let fingerprint = await DirectoryFingerprint.compute(root, showHidden: false)
        XCTAssertNil(fingerprint)
    }

    func testPollingProfileAdaptsToVolumeCharacteristics() {
        let local = DirectoryFingerprint.pollingProfile(isLocalVolume: true, isRemovableVolume: false)
        let removable = DirectoryFingerprint.pollingProfile(isLocalVolume: true, isRemovableVolume: true)
        let network = DirectoryFingerprint.pollingProfile(isLocalVolume: false, isRemovableVolume: false)

        XCTAssertEqual(local.entryLimit, 2_000)
        XCTAssertEqual(local.intervalNanoseconds, 2_000_000_000)
        XCTAssertEqual(removable.entryLimit, 500)
        XCTAssertEqual(removable.intervalNanoseconds, 5_000_000_000)
        XCTAssertEqual(network.entryLimit, 250)
        XCTAssertEqual(network.intervalNanoseconds, 10_000_000_000)
    }

}
