import XCTest
@testable import RBWM

private actor FileSystemBatchCollector {
    private(set) var batches: [[FileItem]] = []

    func append(_ batch: [FileItem]) {
        batches.append(batch)
    }

    func snapshot() -> [[FileItem]] {
        batches
    }

    var deliveredCount: Int {
        batches.reduce(0) { $0 + $1.count }
    }
}

/// Listing against real temporary folders (brief §16).
final class FileSystemServiceTests: XCTestCase {

    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-fs-initial", isDirectory: true)
    private let service = FileSystemService()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-fs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "hello".write(to: root.appendingPathComponent("visible.txt"), atomically: true, encoding: .utf8)
        try "secret".write(to: root.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("subfolder", isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)  // best-effort cleanup of a temp folder
    }

    func testHiddenFilesAreExcludedByDefault() async throws {
        let names = try await service.list(root, showHidden: false).map(\.name)
        XCTAssertTrue(names.contains("visible.txt"))
        XCTAssertFalse(names.contains(".hidden"))
    }

    func testHiddenFilesAppearWhenShown() async throws {
        let names = try await service.list(root, showHidden: true).map(\.name)
        XCTAssertTrue(names.contains(".hidden"))
    }

    func testFolderAndFileAreClassifiedCorrectly() async throws {
        let items = try await service.list(root, showHidden: false)
        let folder = try XCTUnwrap(items.first { $0.name == "subfolder" })
        let file = try XCTUnwrap(items.first { $0.name == "visible.txt" })
        XCTAssertTrue(folder.isDirectory)
        XCTAssertNil(folder.size)
        XCTAssertFalse(file.isDirectory)
        XCTAssertEqual(file.size, 5)
    }

    func testMissingFolderReportsNotFound() async {
        let missing = root.appendingPathComponent("does-not-exist", isDirectory: true)
        do {
            _ = try await service.list(missing, showHidden: false)
            XCTFail("Expected a notFound error")
        } catch let error as FileSystemError {
            XCTAssertEqual(error, .notFound(missing))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testFileSystemErrorMessagesAreUserFacing() {
        let url = URL(fileURLWithPath: "/tmp")
        XCTAssertFalse(FileSystemError.permissionDenied(url).userMessage.isEmpty)
        XCTAssertFalse(FileSystemError.notFound(url).userMessage.isEmpty)
    }
    func testListingEnumeratesOnlyDirectChildren() async throws {
        let nestedFolder = root.appendingPathComponent("subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedFolder, withIntermediateDirectories: true)
        try "nested".write(
            to: nestedFolder.appendingPathComponent("inside.txt"),
            atomically: true,
            encoding: .utf8
        )

        let items = try await service.list(root, showHidden: false)
        let names = Set(items.map(\.name))

        XCTAssertTrue(names.contains("subfolder"))
        XCTAssertFalse(names.contains("inside.txt"))
    }

    func testListingRejectsAFileAsTheRootLocation() async throws {
        let file = root.appendingPathComponent("visible.txt")
        try "file".write(to: file, atomically: true, encoding: .utf8)
        do {
            _ = try await service.list(file, showHidden: false)
            XCTFail("A file cannot be enumerated as a directory.")
        } catch let error as FileSystemError {
            XCTAssertEqual(error, .unreadable(file))
        }
    }

    func testBatchedListingPreservesDirectChildrenAndBatchBounds() async throws {
        for index in 0..<7 {
            try "item".write(
                to: root.appendingPathComponent("batch-\\(index).txt"),
                atomically: true,
                encoding: .utf8
            )
        }
        let nested = root.appendingPathComponent("subfolder", isDirectory: true)
        try "nested".write(
            to: nested.appendingPathComponent("nested-only.txt"),
            atomically: true,
            encoding: .utf8
        )

        let collector = FileSystemBatchCollector()
        try await service.listBatches(root, showHidden: false, batchSize: 2) { batch in
            await collector.append(batch)
        }

        let batches = await collector.snapshot()
        XCTAssertGreaterThan(batches.count, 1)
        XCTAssertTrue(batches.allSatisfy { !$0.isEmpty && $0.count <= 2 })
        let names = batches.flatMap { $0.map(\\.name) }
        XCTAssertEqual(names.count, Set(names).count)
        XCTAssertTrue(names.contains("visible.txt"))
        XCTAssertTrue(names.contains("subfolder"))
        XCTAssertFalse(names.contains("nested-only.txt"))
        XCTAssertFalse(names.contains(".hidden"))
    }

    func testBatchedListingStopsWhenConsumerRequestsCancellation() async throws {
        for index in 0..<20 {
            try "item".write(
                to: root.appendingPathComponent("cancel-\\(index).txt"),
                atomically: true,
                encoding: .utf8
            )
        }

        let collector = FileSystemBatchCollector()
        do {
            try await service.listBatches(root, showHidden: false, batchSize: 1) { batch in
                await collector.append(batch)
                if await collector.deliveredCount >= 3 {
                    throw CancellationError()
                }
            }
            XCTFail("Expected the consumer cancellation to stop enumeration.")
        } catch is CancellationError {
            // Expected: the enumerator propagates cancellation from the callback.
        }

        let delivered = await collector.deliveredCount
        XCTAssertEqual(delivered, 3)
    }

}
