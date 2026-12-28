import XCTest
@testable import RBWM

final class FileURLBatchTests: XCTestCase {
    func testDragPayloadIncludesTheSelectionWhenTheDraggedItemIsSelected() {
        let first = URL(fileURLWithPath: "/tmp/first.txt")
        let second = URL(fileURLWithPath: "/tmp/second.txt")

        let payload = FileURLBatch.dragPayload(for: first, selectedURLs: [first, second])

        XCTAssertEqual(payload.urls, [first, second])
    }

    func testDragPayloadFallsBackToTheDraggedItemWhenSelectionDoesNotContainIt() {
        let dragged = URL(fileURLWithPath: "/tmp/dragged.txt")
        let selected = URL(fileURLWithPath: "/tmp/selected.txt")

        let payload = FileURLBatch.dragPayload(for: dragged, selectedURLs: [selected])

        XCTAssertEqual(payload.urls, [dragged])
    }

    func testBatchRemovesDuplicateURLsWithoutReorderingSelection() {
        let first = URL(fileURLWithPath: "/tmp/first.txt")
        let second = URL(fileURLWithPath: "/tmp/second.txt")

        let payload = FileURLBatch(urls: [first, second, first])

        XCTAssertEqual(payload.urls, [first, second])
    }
}
