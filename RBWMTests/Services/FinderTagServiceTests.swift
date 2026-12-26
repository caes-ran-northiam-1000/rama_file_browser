import XCTest
@testable import RBWM

final class FinderTagServiceTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-finder-tags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTogglePreservesUnrelatedTagsAndCanRemoveOneTag() throws {
        let file = directory.appendingPathComponent("tagged.txt")
        try Data("tags".utf8).write(to: file)
        var values = URLResourceValues()
        values.tagNames = ["Green"]
        try file.setResourceValues(values)

        try FinderTagService.toggle("Red", on: file)
        XCTAssertEqual(Set(try FinderTagService.tags(on: file)), Set(["Green", "Red"]))

        try FinderTagService.toggle("Red", on: file)
        XCTAssertEqual(try FinderTagService.tags(on: file), ["Green"])
    }

    func testClearRemovesAllFinderTags() throws {
        let file = directory.appendingPathComponent("clear-tags.txt")
        try Data("tags".utf8).write(to: file)
        var values = URLResourceValues()
        values.tagNames = ["Blue", "Yellow"]
        try file.setResourceValues(values)

        try FinderTagService.clear(on: file)
        XCTAssertTrue(try FinderTagService.tags(on: file).isEmpty)
    }

    func testBulkTagToggleAddsToAllWhenAnySelectedItemLacksTag() {
        XCTAssertTrue(FinderTagService.shouldAdd("Red", currentTags: [["Blue"], ["Red", "Green"]]))
        XCTAssertFalse(FinderTagService.shouldAdd("Red", currentTags: [["Red"], ["Red", "Green"]]))
        XCTAssertFalse(FinderTagService.shouldAdd("Red", currentTags: []))
    }

    func testSetPreservesUnrelatedTagsAndIsIdempotent() throws {
        let file = directory.appendingPathComponent("set-tags.txt")
        try Data("tags".utf8).write(to: file)
        var values = URLResourceValues()
        values.tagNames = ["Green", "Yellow"]
        var mutableURL = file
        try mutableURL.setResourceValues(values)

        try FinderTagService.set("Red", present: true, on: file)
        try FinderTagService.set("Red", present: true, on: file)
        XCTAssertEqual(Set(try FinderTagService.tags(on: file)), Set(["Green", "Yellow", "Red"]))

        try FinderTagService.set("Red", present: false, on: file)
        XCTAssertEqual(Set(try FinderTagService.tags(on: file)), Set(["Green", "Yellow"]))
    }

    func testClearingAnUntaggedItemIsANoOp() throws {
        let file = directory.appendingPathComponent("untagged.txt")
        try Data("tags".utf8).write(to: file)
        XCTAssertFalse(try FinderTagService.clear(on: file))
        XCTAssertTrue(try FinderTagService.tags(on: file).isEmpty)
    }

    func testUnsupportedTagNameIsRejected() throws {
        let file = directory.appendingPathComponent("invalid-tag.txt")
        try Data("tags".utf8).write(to: file)

        XCTAssertThrowsError(try FinderTagService.toggle("not-a-standard-tag", on: file))
        XCTAssertTrue(try FinderTagService.tags(on: file).isEmpty)
    }
}
