import XCTest
@testable import RBWM

@MainActor
final class WindowModelTests: XCTestCase {
    private func makeWindow(sessionID: String) -> WindowModel {
        WindowModel(
            initialTab: TabModel(location: .folder(URL(fileURLWithPath: "/tmp/first")), viewMode: .grid),
            sessionID: sessionID
        )
    }

    func testTabsNavigateIndependentlyAndRestoreSession() throws {
        let sessionID = "tabs-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }

        let window = makeWindow(sessionID: sessionID)
        let firstID = window.selectedTabID
        let second = TabModel(location: .folder(URL(fileURLWithPath: "/tmp/second")), viewMode: .list)
        window.tabs.append(second)
        window.selectTab(second.id)
        second.navigate(to: .folder(URL(fileURLWithPath: "/tmp/second/child")))
        window.selectTab(firstID)
        window.persistSession()

        let restored = makeWindow(sessionID: sessionID)
        XCTAssertEqual(restored.tabs.count, 2)
        XCTAssertEqual(restored.selectedTabID, firstID)
        XCTAssertEqual(restored.tabs.first(where: { $0.id == second.id })?.location,
                       .folder(URL(fileURLWithPath: "/tmp/second/child")))
    }

    func testVersionThreeSplitSessionMigratesToOrdinaryTabs() throws {
        let sessionID = "v3-migration-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let defaults = UserDefaults.standard
        let window = makeWindow(sessionID: sessionID)
        let firstID = window.selectedTabID
        let second = TabModel(location: .folder(URL(fileURLWithPath: "/tmp/legacy-secondary")), viewMode: .grid)
        window.tabs.append(second)
        window.persistSession()

        let key = "rbwm.windowSession.\(sessionID)"
        let data = try XCTUnwrap(defaults.data(forKey: key))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = 3
        object["dualPaneEnabled"] = true
        object["secondaryTabID"] = second.id.uuidString
        object["activePane"] = "secondary"
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: key)

        let restored = makeWindow(sessionID: sessionID)
        XCTAssertEqual(restored.tabs.count, 2)
        XCTAssertEqual(restored.selectedTabID, firstID)
        XCTAssertEqual(restored.activeTabID, firstID)
        XCTAssertEqual(restored.activeTab.location, .folder(URL(fileURLWithPath: "/tmp/first")))

        let migratedData = try XCTUnwrap(defaults.data(forKey: key))
        let migrated = try XCTUnwrap(JSONSerialization.jsonObject(with: migratedData) as? [String: Any])
        XCTAssertEqual(migrated["version"] as? Int, 5)
        XCTAssertNil(migrated["dualPaneEnabled"])
        XCTAssertNil(migrated["secondaryTabID"])
        XCTAssertNil(migrated["activePane"])
    }

    func testSelectingAndClosingTabsKeepsAValidSelection() {
        let sessionID = "tab-close-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let window = makeWindow(sessionID: sessionID)
        let firstID = window.selectedTabID
        let second = TabModel(location: .recents, viewMode: .list)
        window.tabs.append(second)
        window.selectTab(second.id)
        window.recordClosed(second)
        window.tabs.removeAll { $0.id == second.id }
        window.selectTab(firstID)

        XCTAssertEqual(window.activeTabID, firstID)
        XCTAssertEqual(window.activeTab.id, firstID)
        XCTAssertEqual(window.recentlyClosed.count, 1)
    }
}
