import Darwin
import XCTest
@testable import RBWM

final class DuplicateFileServiceTests: XCTestCase {
    private func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rbwm-duplicate-scan-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testFindsExactDuplicatesButNotSameSizeDifferentContent() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one.txt")
        let two = root.appendingPathComponent("two.txt")
        let other = root.appendingPathComponent("other.txt")
        try Data("identical".utf8).write(to: one)
        try Data("identical".utf8).write(to: two)
        try Data("different".utf8).write(to: other)

        let result = try await DuplicateFileService().scan(root)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups.first?.files.count, 2)
        XCTAssertEqual(result.groups.first?.sizePerFile, 9)
        XCTAssertEqual(result.groups.first?.duplicateLogicalBytes, 9)
        XCTAssertEqual(Set(result.groups.first?.files.map(\.url) ?? []), Set([one, two]))
    }

    func testDoesNotFollowSymbolicLinksOrReportHardLinksAsDuplicates() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("original.bin")
        let copy = root.appendingPathComponent("copy.bin")
        let hardLink = root.appendingPathComponent("hard-link.bin")
        let symbolicLink = root.appendingPathComponent("symbolic-link.bin")
        try Data(repeating: 0x5A, count: 128).write(to: original)
        try Data(repeating: 0x5A, count: 128).write(to: copy)
        try FileManager.default.linkItem(at: original, to: hardLink)
        try FileManager.default.createSymbolicLink(at: symbolicLink, withDestinationURL: original)

        var finalProgress: DuplicateScanProgress?
        let result = try await DuplicateFileService().scan(root) { finalProgress = $0 }
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(Set(result.groups[0].files.map(\.url)), Set([original, copy]))
        XCTAssertFalse(result.groups[0].files.contains { $0.url == hardLink || $0.url == symbolicLink })
        XCTAssertEqual(result.hashedFiles, 2, "Hard-link paths must not be hashed more than once.")
        XCTAssertEqual(finalProgress?.hashCandidates, 2)
        XCTAssertEqual(finalProgress?.hashedFiles, 2)
    }

    func testRejectsARegularFileAsTheScanRoot() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file.txt")
        try Data("file".utf8).write(to: file)

        do {
            _ = try await DuplicateFileService().scan(file)
            XCTFail("Expected a folder-only error.")
        } catch let error as DuplicateFileServiceError {
            XCTAssertEqual(error, .notDirectory(file))
        }
    }

    func testCancellationIsHonoredBeforeEnumeration() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let task = Task { try await DuplicateFileService().scan(root) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation.")
        } catch is CancellationError {
            // Expected.
        }
    }
}
