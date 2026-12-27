import Darwin
import Foundation
import XCTest

@testable import RBWM

private final class FolderSizeProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: FolderSizeProgress?

    func set(_ progress: FolderSizeProgress) {
        lock.lock()
        stored = progress
        lock.unlock()
    }

    func get() -> FolderSizeProgress? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

final class FolderSizeServiceTests: XCTestCase {
    private func makeFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rbwm-folder-size-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testCountsBytesAndDoesNotFollowDirectorySymlinks() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let child = root.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: child.appendingPathComponent("one.txt"))
        try Data("world!!".utf8).write(to: child.appendingPathComponent("two.txt"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked-child"), withDestinationURL: child)

        let finalProgress = FolderSizeProgressRecorder()
        let result = try await FolderSizeService().calculate(root) { finalProgress.set($0) }
        XCTAssertEqual(result.files, 2)
        XCTAssertEqual(result.directories, 1)
        XCTAssertEqual(result.symbolicLinks, 1)
        XCTAssertEqual(result.logicalBytes, Int64(5 + 7 + child.path.utf8.count))
        XCTAssertGreaterThan(result.allocatedBytes, 0)
        XCTAssertEqual(finalProgress.get()?.visitedEntries, 4)
    }

    func testReportsTopFileTypesAndLargestFiles() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("a".utf8).write(to: root.appendingPathComponent("small.txt"))
        try Data(repeating: 0x41, count: 32).write(to: root.appendingPathComponent("large.md"))
        try Data(repeating: 0x42, count: 16).write(to: root.appendingPathComponent("medium.md"))

        let result = try await FolderSizeService().calculate(root)
        XCTAssertEqual(result.typeUsage.first?.fileExtension, ".md")
        XCTAssertEqual(result.typeUsage.first?.files, 2)
        XCTAssertEqual(result.typeUsage.first?.logicalBytes, 48)
        XCTAssertEqual(result.largestFiles.first?.name, "large.md")
        XCTAssertEqual(result.largestFiles.first?.logicalBytes, 32)
    }

    func testHardLinksAreCountedAsPathsButAllocatedBlocksOnlyOnce() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("original.txt")
        try Data("data".utf8).write(to: original)
        try FileManager.default.linkItem(at: original, to: root.appendingPathComponent("alias.txt"))
        var metadata = stat()
        XCTAssertEqual(original.path.withCString { lstat($0, &metadata) }, 0)

        let result = try await FolderSizeService().calculate(root)
        XCTAssertEqual(result.files, 2)
        XCTAssertEqual(result.logicalBytes, 8)
        XCTAssertEqual(result.allocatedBytes, Int64(metadata.st_blocks) * 512)
    }

    func testRejectsARegularFileAsRoot() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("file.txt")
        try Data("file".utf8).write(to: file)

        do {
            _ = try await FolderSizeService().calculate(file)
            XCTFail("Expected a folder-only error.")
        } catch let error as FolderSizeError {
            XCTAssertEqual(error, .notDirectory(file))
        }
    }

    func testHonorsCancellationBeforeEnumeration() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let task = Task { try await FolderSizeService().calculate(root) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation.")
        } catch is CancellationError {
            // Expected.
        }
    }
}
