import XCTest
@testable import RBWM

/// Every registered menu shortcut must map to one unique key combination.
final class ShortcutRegistryTests: XCTestCase {
    func testNoDuplicateKeyCombinations() {
        let combinations = ShortcutRegistry.all.map(\.combination)
        XCTAssertEqual(Set(combinations).count, combinations.count)
    }

    func testEveryShortcutHasAnActionAndSingleKey() {
        XCTAssertFalse(ShortcutRegistry.all.isEmpty)
        for shortcut in ShortcutRegistry.all {
            XCTAssertFalse(shortcut.action.isEmpty)
            XCTAssertEqual(shortcut.key.count, 1)
        }
    }

    func testZoomShortcutsUseCommandPlusAndMinus() {
        XCTAssertEqual(ShortcutRegistry.zoomIn.combination, "command++")
        XCTAssertEqual(ShortcutRegistry.zoomOut.combination, "command+-")
    }

    func testIconSizeZoomStopsAtSmallAndLargePresets() {
        XCTAssertEqual(CardSizePreset.small.smaller, .small)
        XCTAssertEqual(CardSizePreset.large.larger, .large)
        XCTAssertEqual(CardSizePreset.medium.smaller, .small)
        XCTAssertEqual(CardSizePreset.medium.larger, .large)
    }
}
