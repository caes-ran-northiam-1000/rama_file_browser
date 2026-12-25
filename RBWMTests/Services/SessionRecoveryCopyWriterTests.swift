import Foundation
import XCTest
@testable import RBWM

final class SessionRecoveryCopyWriterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-recovery-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRecoveryExportPreservesOriginalBytesAndAtomicallyReplacesDestination() throws {
        let destination = directory.appendingPathComponent("recovery.json")
        let original = Data([0x00, 0xFF, 0xC3, 0x28, 0x7F, 0x0A])
        try SessionRecoveryCopyWriter.write(original, to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), original)

        let replacement = Data(#"{"version":6,"tabs":[]}"#.utf8)
        try SessionRecoveryCopyWriter.write(replacement, to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), replacement)
    }

    func testRecoveryExportRejectsNonFileDestination() {
        XCTAssertThrowsError(
            try SessionRecoveryCopyWriter.write(Data("recovery".utf8), to: URL(string: "https://example.invalid/recovery.json")!)
        ) {
            XCTAssertEqual($0 as? SessionRecoveryCopyError, .fileURLRequired)
        }
    }
}
