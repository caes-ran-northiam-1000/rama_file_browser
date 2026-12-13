import XCTest
@testable import RBWM

final class DuplicateDetectionServiceTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-duplicates-initial", isDirectory: true)
    private let service = DuplicateDetectionService()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-duplicates-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ name: String, contents: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func testFindsByteIdenticalFilesAcrossNestedFolders() async throws {
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        _ = try write("first.txt", contents: "same bytes")
        _ = try write("second.bin", contents: "same bytes", in: nested)
        // Different byte length: this should be excluded before SHA-256 hashing.
        _ = try write("different.txt", contents: "different length")

        let result = try await service.scan(in: root)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(Set(result.groups[0].urls.map(\.lastPathComponent)), Set(["first.txt", "second.bin"]))
        XCTAssertEqual(result.groups[0].sha256.count, 64)
        XCTAssertEqual(result.groups[0].size, 10)
        XCTAssertEqual(result.scannedFileCount, 3)
        XCTAssertEqual(result.hashedFileCount, 2)
    }

    func testSameSizeButDifferentContentsAreNotDuplicates() async throws {
        _ = try write("one.txt", contents: "alpha")
        _ = try write("two.txt", contents: "bravo")
        let result = try await service.scan(in: root)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(result.hashedFileCount, 2)
    }

    func testHiddenFilesFollowPreference() async throws {
        _ = try write("visible.txt", contents: "shared")
        _ = try write(".hidden.txt", contents: "shared")
        let visible = try await service.scan(in: root)
        XCTAssertTrue(visible.groups.isEmpty)
        let included = try await service.scan(in: root, includingHidden: true)
        XCTAssertEqual(included.groups.first?.urls.count, 2)
    }

    func testSymbolicLinksAndPackagesAreNotHashedAsRegularFiles() async throws {
        _ = try write("original.txt", contents: "same")
        let link = root.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("original.txt"))
        let package = root.appendingPathComponent("Example.app", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        _ = try write("inside.txt", contents: "same", in: package)

        let result = try await service.scan(in: root)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(result.scannedFileCount, 1)
    }

    func testScanRequiresDirectory() async throws {
        let file = try write("file.txt", contents: "content")
        do {
            _ = try await service.scan(in: file)
            XCTFail("Expected folderRequired")
        } catch {
            XCTAssertEqual(error as? DuplicateDetectionError, .folderRequired)
        }
    }
}
