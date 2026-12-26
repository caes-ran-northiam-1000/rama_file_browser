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
        XCTAssertEqual(migrated["version"] as? Int, 6)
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
    func testRecentlyClosedTabRestoresNavigationSelectionAndScrollState() throws {
        let sessionID = "closed-state-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }

        let window = makeWindow(sessionID: sessionID)
        let first = window.activeTab
        let closed = TabModel(location: .folder(URL(fileURLWithPath: "/tmp/closed")), viewMode: .columns)
        closed.navigate(to: .folder(URL(fileURLWithPath: "/tmp/closed/child")))
        closed.navigate(to: .folder(URL(fileURLWithPath: "/tmp/closed/child/grandchild")))
        closed.sortKey = .size
        closed.sortAscending = false
        closed.selection = [URL(fileURLWithPath: "/tmp/closed/child/grandchild/file.txt")]
        closed.scrollAnchor = URL(fileURLWithPath: "/tmp/closed/child/grandchild/anchor.txt")

        window.tabs.append(closed)
        window.selectTab(closed.id)
        window.recordClosed(closed)
        window.tabs.removeAll { $0.id == closed.id }
        window.selectTab(first.id)
        window.persistSession()

        let restoredWindow = makeWindow(sessionID: sessionID)
        let reopened = try XCTUnwrap(restoredWindow.restoreRecentlyClosed())
        XCTAssertEqual(reopened.id, closed.id)
        XCTAssertEqual(reopened.snapshot.location, closed.snapshot.location)
        XCTAssertEqual(reopened.snapshot.backStack, closed.snapshot.backStack)
        XCTAssertEqual(reopened.snapshot.selection, closed.snapshot.selection)
        XCTAssertEqual(reopened.snapshot.scrollAnchor, closed.snapshot.scrollAnchor)
        XCTAssertEqual(reopened.viewMode, .columns)
        XCTAssertEqual(reopened.sortKey, .size)
        XCTAssertFalse(reopened.sortAscending)
    }

    func testMovingTabsPreservesSelectionAndPersistsOrder() {
        let sessionID = "tab-reorder-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let window = makeWindow(sessionID: sessionID)
        let first = window.tabs[0]
        let second = TabModel(location: .folder(URL(fileURLWithPath: "/tmp/second")), viewMode: .grid)
        let third = TabModel(location: .folder(URL(fileURLWithPath: "/tmp/third")), viewMode: .list)
        window.tabs.append(contentsOf: [second, third])
        window.selectTab(second.id)

        window.moveTab(second.id, by: 1)

        XCTAssertEqual(window.tabs.map(\.id), [first.id, third.id, second.id])
        XCTAssertEqual(window.selectedTabID, second.id)
    }

    func testAdjacentTabSelectionWrapsAndPersists() {
        let sessionID = "tab-cycle-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let window = makeWindow(sessionID: sessionID)
        let first = window.activeTab
        let second = TabModel(location: .recents, viewMode: .list)
        let third = TabModel(location: .pinned, viewMode: .gallery)
        window.tabs.append(contentsOf: [second, third])

        window.selectAdjacentTab(by: 1)
        XCTAssertEqual(window.selectedTabID, second.id)
        window.selectAdjacentTab(by: 1)
        XCTAssertEqual(window.selectedTabID, third.id)
        window.selectAdjacentTab(by: 1)
        XCTAssertEqual(window.selectedTabID, first.id)
        window.selectAdjacentTab(by: -1)
        XCTAssertEqual(window.selectedTabID, third.id)
    }

    func testNamedWorkspaceRestoresTabsSelectionAndWindowPreferences() throws {
        let sessionID = "workspace-restore-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "rbwm.windowSession.\(sessionID)") }
        let window = makeWindow(sessionID: sessionID)
        let first = window.activeTab
        first.viewMode = .gallery
        first.sortKey = .dateModified
        first.filters.finderTags = ["Blue"]
        let second = TabModel(location: .folder(URL(fileURLWithPath: "/tmp/workspace-second")), viewMode: .columns)
        second.sortKey = .size
        second.sortAscending = false
        window.tabs.append(second)
        window.selectTab(second.id)
        window.showSidebar = false
        window.showPathBar = false
        window.showHidden = true
        window.cardSize = .large
        window.cornerStyle = .extraLarge
        let workspace = window.makeWorkspaceSnapshot(named: "Research")

        let changedTab = TabModel(location: .recents, viewMode: .list)
        window.tabs = [changedTab]
        window.selectedTabID = changedTab.id
        window.restoreWorkspace(workspace)

        XCTAssertEqual(window.tabs.map(\.location), [
            .folder(URL(fileURLWithPath: "/tmp/first")),
            .folder(URL(fileURLWithPath: "/tmp/workspace-second"))
        ])
        XCTAssertEqual(window.selectedTabID, second.id)
        XCTAssertEqual(window.activeTab.viewMode, .columns)
        XCTAssertEqual(window.activeTab.sortKey, .size)
        XCTAssertFalse(window.activeTab.sortAscending)
        XCTAssertEqual(window.tabs[0].filters.finderTags, ["Blue"])
        XCTAssertFalse(window.showSidebar)
        XCTAssertFalse(window.showPathBar)
        XCTAssertTrue(window.showHidden)
        XCTAssertEqual(window.cardSize, .large)
        XCTAssertEqual(window.cornerStyle, .extraLarge)
        XCTAssertGreaterThan(window.workspaceRevision, 0)
        XCTAssertTrue(window.recentlyClosed.contains { $0.location == .recents })
    }

    func testCorruptSessionPayloadIsPreservedAndReported() {
        let sessionID = "corrupt-session-\(UUID().uuidString)"
        let key = "rbwm.windowSession.\(sessionID)"
        let recoveryKey = "rbwm.windowSession.recovery.\(sessionID)"
        let damaged = Data("not a valid session".utf8)
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: recoveryKey)
        }
        UserDefaults.standard.set(damaged, forKey: key)

        let window = makeWindow(sessionID: sessionID)

        XCTAssertEqual(window.tabs.count, 1)
        XCTAssertNotNil(window.sessionRecoveryNotice)
        XCTAssertEqual(UserDefaults.standard.data(forKey: recoveryKey), damaged)
        XCTAssertEqual(window.sessionRecoveryData, damaged)

        window.persistSession()
        XCTAssertEqual(UserDefaults.standard.data(forKey: recoveryKey), damaged)
    }

    func testFutureSessionSchemaIsBackedUpBeforeFallback() throws {
        let sessionID = "future-session-\(UUID().uuidString)"
        let key = "rbwm.windowSession.\(sessionID)"
        let recoveryKey = "rbwm.windowSession.recovery.\(sessionID)"
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.removeObject(forKey: recoveryKey)
        }

        let source = makeWindow(sessionID: sessionID)
        source.persistSession()
        let current = try XCTUnwrap(UserDefaults.standard.data(forKey: key))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: current) as? [String: Any])
        json["version"] = 99
        let future = try JSONSerialization.data(withJSONObject: json)
        UserDefaults.standard.set(future, forKey: key)

        let restored = makeWindow(sessionID: sessionID)

        XCTAssertNotNil(restored.sessionRecoveryNotice)
        XCTAssertEqual(UserDefaults.standard.data(forKey: recoveryKey), future)
        XCTAssertEqual(restored.tabs.count, 1)
    }

}
