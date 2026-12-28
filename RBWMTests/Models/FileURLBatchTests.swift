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

    func testCutClipboardTracksSelectedPathsAndPasteboardGeneration() {
        let first = URL(fileURLWithPath: "/tmp/first.txt")
        let second = URL(fileURLWithPath: "/tmp/second.txt")
        let state = FileCutClipboard.encode([first, second], pasteboardChangeCount: 42)

        XCTAssertTrue(FileCutClipboard.contains(first, state: state, pasteboardChangeCount: 42))
        XCTAssertTrue(FileCutClipboard.contains(second, state: state, pasteboardChangeCount: 42))
        XCTAssertFalse(FileCutClipboard.contains(first, state: state, pasteboardChangeCount: 43))
        XCTAssertFalse(FileCutClipboard.contains(URL(fileURLWithPath: "/tmp/other.txt"), state: state, pasteboardChangeCount: 42))
    }

    func testCutClipboardEmptySelectionHasNoActiveState() {
        XCTAssertEqual(FileCutClipboard.encode([], pasteboardChangeCount: 10), "")
        XCTAssertFalse(FileCutClipboard.contains(
            URL(fileURLWithPath: "/tmp/first.txt"),
            state: "",
            pasteboardChangeCount: 10
        ))
    }

    func testBatchRemovesDuplicateURLsWithoutReorderingSelection() {
        let first = URL(fileURLWithPath: "/tmp/first.txt")
        let second = URL(fileURLWithPath: "/tmp/second.txt")

        let payload = FileURLBatch(urls: [first, second, first])

        XCTAssertEqual(payload.urls, [first, second])
    }
}
