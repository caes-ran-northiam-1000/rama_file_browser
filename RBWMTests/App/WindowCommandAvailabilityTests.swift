import XCTest
@testable import RBWM

final class WindowCommandAvailabilityTests: XCTestCase {
    func testSelectionActionsRequireOneOrMoreSelectedItems() {
        let empty = WindowCommandAvailability(
            selectedItemCount: 0,
            visibleItemCount: 12,
            isBrowsingFolder: true,
            isDualPaneEnabled: true
        )
        XCTAssertFalse(empty.hasSelection)
        XCTAssertFalse(empty.hasSingleSelection)
        XCTAssertTrue(empty.canSelectAll)
        XCTAssertTrue(empty.canPasteIntoLocation)
        XCTAssertFalse(empty.canCreateFolderWithSelection)

        let single = WindowCommandAvailability(
            selectedItemCount: 1,
            visibleItemCount: 12,
            isBrowsingFolder: true,
            isDualPaneEnabled: true
        )
        XCTAssertTrue(single.hasSelection)
        XCTAssertTrue(single.hasSingleSelection)
        XCTAssertTrue(single.canCreateFolderWithSelection)

        let multiple = WindowCommandAvailability(
            selectedItemCount: 3,
            visibleItemCount: 12,
            isBrowsingFolder: true,
            isDualPaneEnabled: true
        )
        XCTAssertTrue(multiple.hasSelection)
        XCTAssertFalse(multiple.hasSingleSelection)
        XCTAssertTrue(multiple.canCreateFolderWithSelection)
    }

    func testSearchAndRecentsLocationsDoNotEnableFolderPaste() {
        let availability = WindowCommandAvailability(
            selectedItemCount: 2,
            visibleItemCount: 5,
            isBrowsingFolder: false,
            isDualPaneEnabled: false
        )
        XCTAssertTrue(availability.hasSelection)
        XCTAssertFalse(availability.canPasteIntoLocation)
        XCTAssertFalse(availability.canCreateFolderWithSelection)
    }

    func testEmptyFolderDisablesSelectAllButAllowsFolderOperations() {
        let availability = WindowCommandAvailability(
            selectedItemCount: 0,
            visibleItemCount: 0,
            isBrowsingFolder: true,
            isDualPaneEnabled: true
        )
        XCTAssertFalse(availability.canSelectAll)
        XCTAssertTrue(availability.canPasteIntoLocation)
    }
}
