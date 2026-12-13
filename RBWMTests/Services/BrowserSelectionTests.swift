import AppKit
import XCTest
@testable import RBWM

final class BrowserSelectionTests: XCTestCase {
    private let ids = [
        URL(fileURLWithPath: "/tmp/one"),
        URL(fileURLWithPath: "/tmp/two"),
        URL(fileURLWithPath: "/tmp/three"),
        URL(fileURLWithPath: "/tmp/four")
    ]

    func testPlainClickReplacesSelectionAndSetsAnchor() {
        let result = BrowserSelection.applying(
            itemID: ids[1],
            orderedIDs: ids,
            currentSelection: [ids[0], ids[3]],
            anchorID: ids[0],
            modifiers: []
        )
        XCTAssertEqual(result.selectedIDs, [ids[1]])
        XCTAssertEqual(result.anchorID, ids[1])
    }

    func testCommandClickTogglesOneItemWithoutDroppingOtherSelection() {
        let result = BrowserSelection.applying(
            itemID: ids[1],
            orderedIDs: ids,
            currentSelection: [ids[0], ids[1]],
            anchorID: ids[0],
            modifiers: [.command]
        )
        XCTAssertEqual(result.selectedIDs, [ids[0]])
        XCTAssertEqual(result.anchorID, ids[1])
    }

    func testShiftClickSelectsInclusiveRange() {
        let result = BrowserSelection.applying(
            itemID: ids[3],
            orderedIDs: ids,
            currentSelection: [ids[0]],
            anchorID: ids[0],
            modifiers: [.shift]
        )
        XCTAssertEqual(result.selectedIDs, Set(ids))
        XCTAssertEqual(result.anchorID, ids[0])
    }

    func testCommandShiftClickAddsInclusiveRange() {
        let result = BrowserSelection.applying(
            itemID: ids[2],
            orderedIDs: ids,
            currentSelection: [ids[3]],
            anchorID: ids[0],
            modifiers: [.command, .shift]
        )
        XCTAssertEqual(result.selectedIDs, Set(ids))
        XCTAssertEqual(result.anchorID, ids[0])
    }
}
