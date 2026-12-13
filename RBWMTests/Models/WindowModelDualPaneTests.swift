import XCTest
@testable import RBWM

@MainActor
final class WindowModelDualPaneTests: XCTestCase {
    private func makeWindow(sessionID: String) -> WindowModel {
        WindowModel(
            initialTab: TabModel(location: .folder(URL(fileURLWithPath: "/tmp/primary")), viewMode: .grid),
            sessionID: sessionID
        )
    }

    func testDualPaneMaintainsIndependentNavigationAndRestoresSession() throws {
        let sessionID = "dual-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }

        let window = makeWindow(sessionID: sessionID)
        let primaryID = window.selectedTabID
        guard let secondary = window.openSecondaryPane() else {
            XCTFail("A secondary pane should be created.")
            return
        }
        let secondaryID = secondary.id

        window.primaryTab.navigate(to: .folder(URL(fileURLWithPath: "/tmp/primary/one")))
        secondary.navigate(to: .folder(URL(fileURLWithPath: "/tmp/secondary/two")))
        window.focus(.primary)
        window.persistSession()

        let restored = makeWindow(sessionID: sessionID)
        XCTAssertTrue(restored.dualPaneEnabled)
        XCTAssertEqual(restored.selectedTabID, primaryID)
        XCTAssertEqual(restored.secondaryTabID, secondaryID)
        XCTAssertEqual(restored.activePane, .primary)
        XCTAssertEqual(restored.primaryTab.location, .folder(URL(fileURLWithPath: "/tmp/primary/one")))
        XCTAssertEqual(restored.secondaryTab?.location, .folder(URL(fileURLWithPath: "/tmp/secondary/two")))
    }

    func testTabSelectionTargetsTheFocusedPane() throws {
        let sessionID = "dual-select-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let window = makeWindow(sessionID: sessionID)
        guard let secondary = window.openSecondaryPane() else {
            XCTFail("A secondary pane should be created.")
            return
        }
        let primaryID = window.selectedTabID
        let third = TabModel(location: .recents, viewMode: .list)
        window.tabs.append(third)

        window.selectTab(third.id)
        XCTAssertEqual(window.secondaryTabID, third.id)
        XCTAssertEqual(window.selectedTabID, primaryID)
        XCTAssertEqual(window.activeTabID, third.id)

        window.selectTab(primaryID)
        XCTAssertEqual(window.activePane, .primary)
        XCTAssertEqual(window.activeTabID, primaryID)
        XCTAssertEqual(window.secondaryTabID, secondary.id)
    }

    func testLegacyVersionTwoSessionRestoresAsSinglePane() throws {
        let sessionID = "dual-legacy-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }

        let original = makeWindow(sessionID: sessionID)
        original.persistSession()
        let key = "rbwm.windowSession.\(sessionID)"
        let data = try XCTUnwrap(defaults.data(forKey: key))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = 2
        object.removeValue(forKey: "dualPaneEnabled")
        object.removeValue(forKey: "secondaryTabID")
        object.removeValue(forKey: "activePane")
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: key)

        let restored = makeWindow(sessionID: sessionID)
        XCTAssertFalse(restored.dualPaneEnabled)
        XCTAssertNil(restored.secondaryTabID)
        XCTAssertEqual(restored.activePane, .primary)
    }

    func testClosingSecondaryPaneKeepsItsTabAvailableInTheTabStrip() {
        let sessionID = "dual-close-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let window = makeWindow(sessionID: sessionID)
        guard let secondary = window.openSecondaryPane() else {
            XCTFail("A secondary pane should be created.")
            return
        }
        window.closeSecondaryPane()

        XCTAssertFalse(window.dualPaneEnabled)
        XCTAssertNil(window.secondaryTabID)
        XCTAssertEqual(window.activePane, .primary)
        XCTAssertTrue(window.tabs.contains(where: { $0.id == secondary.id }))
    }
}
