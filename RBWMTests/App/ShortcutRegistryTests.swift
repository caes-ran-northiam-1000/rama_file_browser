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
            XCTAssertTrue(
                shortcut.key.count == 1 || ["space", "return", "delete", "up", "down"].contains(shortcut.key),
                "Unexpected key name: \(shortcut.key)"
            )
        }
    }

    func testFinderShortcutCorrections() {
        XCTAssertEqual(ShortcutRegistry.closeAllWindows.combination, "command+option+w")
        XCTAssertEqual(ShortcutRegistry.quickLook.combination, "command+y")
        XCTAssertEqual(ShortcutRegistry.showOriginal.combination, "command+r")
        XCTAssertFalse(ShortcutRegistry.all.contains {
            $0.combination == "command+option+a"
        })
        XCTAssertEqual(ShortcutRegistry.gallery.combination, "command+4")
        XCTAssertTrue(ShortcutRegistry.all.contains {
            $0.combination == "command+4"
        })
    }

    func testFinderLocationShortcuts() {
        XCTAssertEqual(ShortcutRegistry.desktop.combination, "command+shift+d")
        XCTAssertEqual(ShortcutRegistry.downloads.combination, "command+option+l")
        XCTAssertEqual(ShortcutRegistry.documents.combination, "command+shift+o")
        XCTAssertEqual(ShortcutRegistry.recents.combination, "command+shift+f")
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
    func testTabCyclingShortcuts() {
        XCTAssertEqual(ShortcutRegistry.nextTab.combination, "control+tab")
        XCTAssertEqual(ShortcutRegistry.previousTab.combination, "control+shift+tab")
    }

    func testQuickOpenRemainsDistinctFromPrint() {
        XCTAssertEqual(ShortcutRegistry.quickOpen.combination, "command+shift+p")
        XCTAssertEqual(ShortcutRegistry.print.combination, "command+p")
    }

}
