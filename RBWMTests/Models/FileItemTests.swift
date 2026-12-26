import XCTest
@testable import RBWM

/// FileItem reads resource values from real files (brief §6, review item 2).
final class FileItemTests: XCTestCase {

    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-item-initial", isDirectory: true)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-item-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)  // best-effort cleanup of a temp folder
    }

    func testRegularFileHasSizeAndIsNotDirectory() throws {
        let url = root.appendingPathComponent("note.txt")
        try "hello".write(to: url, atomically: true, encoding: .utf8)

        let item = try FileItem(url: url)
        XCTAssertEqual(item.name, "note.txt")
        XCTAssertFalse(item.isDirectory)
        XCTAssertEqual(item.size, 5)
        XCTAssertFalse(item.isSymlink)
    }

    func testFolderHasNoSize() throws {
        let url = root.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let item = try FileItem(url: url)
        XCTAssertTrue(item.isDirectory)
        XCTAssertNil(item.size)
    }

    func testDotFileIsHidden() throws {
        let url = root.appendingPathComponent(".env")
        try "x".write(to: url, atomically: true, encoding: .utf8)

        let item = try FileItem(url: url)
        XCTAssertTrue(item.isHidden)
    }

    func testSymlinkIsDetected() throws {
        let target = root.appendingPathComponent("target.txt")
        let link = root.appendingPathComponent("link.txt")
        try "x".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let item = try FileItem(url: link)
        XCTAssertTrue(item.isSymlink)
    }

    func testFinderTagsAreLoadedIntoTheFileSnapshot() throws {
        let url = root.appendingPathComponent("tagged.txt")
        try "hello".write(to: url, atomically: true, encoding: .utf8)
        var values = URLResourceValues()
        values.tagNames = ["Green", "Blue"]
        var mutableURL = url
        try mutableURL.setResourceValues(values)
        XCTAssertEqual(Set(try FileItem(url: url).finderTags), Set(["Green", "Blue"]))
    }

    func testMissingItemThrows() {
        let missing = root.appendingPathComponent("gone.txt")
        XCTAssertThrowsError(try FileItem(url: missing))
    }
}
