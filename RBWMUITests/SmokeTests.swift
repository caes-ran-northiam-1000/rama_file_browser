import XCTest

/// Launch and basic navigation (brief §16). Runs against the built app.
@MainActor
final class SmokeTests: XCTestCase {

    private func expectTrue(_ actual: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(actual, message, file: file, line: line)
    }

    private func expectFalse(_ actual: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(actual, message, file: file, line: line)
    }

    private func expectEqual<Value: Equatable>(
        _ actual: Value, _ expected: Value, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual, expected, message, file: file, line: line)
    }

    private func expectGreaterThan<Value: Comparable>(
        _ actual: Value, _ expected: Value, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThan(actual, expected, message, file: file, line: line)
    }

    private func expectGreaterThanOrEqual<Value: Comparable>(
        _ actual: Value, _ expected: Value, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(actual, expected, message, file: file, line: line)
    }

    private var temporaryFolder: URL?

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        if let temporaryFolder {
            try? FileManager.default.removeItem(at: temporaryFolder)
        }
        try await super.tearDown()
    }

    private func launchInTemporaryFolder(_ app: XCUIApplication) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolder = folder
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()
    }

    private func waitForFrameWidth(
        _ element: XCUIElement,
        relativeTo width: CGFloat,
        shouldIncrease: Bool,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let currentWidth = element.frame.width
            if shouldIncrease ? currentWidth > width : abs(currentWidth - width) < 1 {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let finalWidth = element.frame.width
        return shouldIncrease ? finalWidth > width : abs(finalWidth - width) < 1
    }

    @MainActor
    private func assertExists(
        _ element: XCUIElement,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let exists = element.waitForExistence(timeout: timeout)
        expectTrue(exists, "Expected UI element to appear.", file: file, line: line)
    }

    @MainActor
    private func waitForTabCount(
        _ app: XCUIApplication,
        expected: Int,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let tabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.open."))
        while Date() < deadline {
            if tabs.count == expected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return tabs.count == expected
    }

    func testAppLaunchesWithTitle() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        let mainWindow = app.windows.firstMatch
        expectTrue(mainWindow.waitForExistence(timeout: 10))
        expectEqual(mainWindow.title, "Rama File Browser")
    }

    func testSidebarToggleHidesAndShowsSidebar() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let toggle = app.buttons["Toggle sidebar"]
        expectTrue(toggle.waitForExistence(timeout: 10))
        let sidebar = app.descendants(matching: .any)["sidebar"]
        expectTrue(sidebar.waitForExistence(timeout: 5), "Sidebar should be visible at launch")

        toggle.click()
        expectTrue(sidebar.waitForNonExistence(timeout: 3), "Sidebar should hide after toggling")

        toggle.click()
        expectTrue(sidebar.waitForExistence(timeout: 3), "Sidebar should show again after toggling")
    }

    func testSidebarDividerResizesSidebar() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let sidebar = app.descendants(matching: .any)["sidebar"]
        let resizeHandle = app.buttons["Resize pane"].firstMatch
        expectTrue(sidebar.waitForExistence(timeout: 10))
        expectTrue(resizeHandle.waitForExistence(timeout: 5))
        let initialWidth = sidebar.frame.width

        let start = resizeHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let destination = start.withOffset(CGVector(dx: 50, dy: 0))
        start.press(forDuration: 0.1, thenDragTo: destination)

        expectGreaterThan(sidebar.frame.width, initialWidth)
    }

    func testHiddenFilesToolbarToggleShowsAndHidesHiddenItems() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("rbwm-hidden-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let hiddenName = ".hidden-item.txt"
        try Data("hidden".utf8).write(to: root.appendingPathComponent(hiddenName))
        defer { try? fileManager.removeItem(at: root) }

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmStartFolder", root.path]
        app.launch()

        let hiddenItem = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", hiddenName))
            .firstMatch
        let hideHiddenFiles = app.buttons["Hide hidden files"]
        if hideHiddenFiles.exists {
            hideHiddenFiles.click()
        }
        expectFalse(hiddenItem.exists)

        app.buttons["Show hidden files"].click()
        expectTrue(app.buttons["Hide hidden files"].waitForExistence(timeout: 5))
        expectTrue(hiddenItem.waitForExistence(timeout: 10))
        app.buttons["Hide hidden files"].click()
        expectTrue(hiddenItem.waitForNonExistence(timeout: 10))
    }

    func testNewTabAddsATab() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        let newTab = app.buttons["New tab"]
        expectTrue(newTab.waitForExistence(timeout: 10))
        newTab.click()
        app.buttons["Tab switcher"].click()
        expectGreaterThanOrEqual(app.buttons.matching(identifier: "Close tab").count, 2)
    }

    func testSearchButtonOpensDedicatedSearchWindow() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let searchButton = app.buttons["Search files"]
        expectTrue(searchButton.waitForExistence(timeout: 10))
        searchButton.click()

        let searchWindow = app.windows.matching(
            NSPredicate(format: "title CONTAINS %@", "Search")
        ).firstMatch
        expectTrue(searchWindow.waitForExistence(timeout: 5))
        let searchField = searchWindow.textFields["search.window.query"]
        expectTrue(searchField.waitForExistence(timeout: 5))
        searchField.click()
        searchField.typeText("report")
        expectEqual(searchField.value as? String, "report")
    }

    func testMoreOptionsButtonOpensOptionsPanel() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let moreOptions = app.buttons["more.options"]
        expectTrue(moreOptions.waitForExistence(timeout: 10))
        moreOptions.click()

        expectTrue(app.descendants(matching: .any)["options.panel"].waitForExistence(timeout: 5))
        expectTrue(app.buttons["Refresh"].exists)
    }

    func testNavigateIntoFolderAndBack() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("rbwm-ui-\(UUID().uuidString)", isDirectory: true)
        let child = root.appendingPathComponent("child", isDirectory: true)
        try fileManager.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }  // best-effort cleanup of a temp folder

        let app = XCUIApplication()
        app.launchArguments = [
            "-rbwmStartFolder", root.path,
            "-rbwm.defaultViewMode", "grid"
        ]
        app.launch()

        let folderCard = app.descendants(matching: .any)["child, Folder"]
        expectTrue(folderCard.waitForExistence(timeout: 10))
        folderCard.doubleClick()

        let back = app.buttons["Back"]
        expectTrue(back.waitForExistence(timeout: 5))
        back.click()
        expectTrue(app.descendants(matching: .any)["child, Folder"].waitForExistence(timeout: 5))
    }

    func testZoomCommandsResizeGridItems() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("rbwm-zoom-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root.appendingPathComponent("child", isDirectory: true),
                                       withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let app = XCUIApplication()
        app.launchArguments = [
            "-rbwmStartFolder", root.path,
            "-rbwm.defaultViewMode", "grid"
        ]
        app.launch()

        let folder = app.descendants(matching: .any)["child, Folder"]
        expectTrue(folder.waitForExistence(timeout: 10))
        app.typeKey("-", modifierFlags: .command)
        let originalFrame = folder.frame

        app.typeKey("+", modifierFlags: .command)
        app.typeKey("+", modifierFlags: .command)
        expectTrue(waitForFrameWidth(folder, relativeTo: originalFrame.width, shouldIncrease: true, timeout: 5))

        app.typeKey("-", modifierFlags: .command)
        expectTrue(waitForFrameWidth(folder, relativeTo: originalFrame.width, shouldIncrease: false, timeout: 5))
    }
    func testTabDropdownCanSwitchAndCloseTabs() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let newTab = app.buttons["New tab"]
        expectTrue(newTab.waitForExistence(timeout: 10))
        newTab.click()

        let switcher = app.buttons["Tab switcher"]
        expectTrue(switcher.waitForExistence(timeout: 5))
        switcher.click()
        let openTabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.open."))
        expectEqual(openTabs.count, 2)
        openTabs.element(boundBy: 0).click()
        switcher.click()
        expectEqual(openTabs.element(boundBy: 0).value as? String, "Selected")

        let closeTabs = app.buttons.matching(identifier: "Close tab")
        expectEqual(closeTabs.count, 2)
        closeTabs.element(boundBy: 1).click()
        expectEqual(openTabs.count, 1)
    }

    func testGalleryModeShowsPreviewAndFilmstrip() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("rbwm-gallery-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("first".utf8).write(to: root.appendingPathComponent("first.txt"))
        try Data("second".utf8).write(to: root.appendingPathComponent("second.txt"))
        defer { try? fileManager.removeItem(at: root) }

        let app = XCUIApplication()
        app.launchArguments = [
            "-rbwmStartFolder", root.path,
            "-rbwm.defaultViewMode", "grid"
        ]
        app.launch()
        app.typeKey("4", modifierFlags: .command)

        expectTrue(app.descendants(matching: .any)["gallery.browser"].waitForExistence(timeout: 10))
        expectTrue(app.descendants(matching: .any)["gallery.preview"].waitForExistence(timeout: 5))
        expectTrue(app.descendants(matching: .any)["gallery.filmstrip"].exists)
        expectTrue(app.buttons["gallery.open"].exists)
    }

    func testRecentlyClosedTabCanBeReopenedFromTabDropdown() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-reopen-tab-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()

        let newTab = app.buttons["New tab"]
        expectTrue(newTab.waitForExistence(timeout: 10))
        newTab.click()
        app.buttons["Tab switcher"].click()
        let closeTabs = app.buttons.matching(identifier: "Close tab")
        expectEqual(closeTabs.count, 2)
        closeTabs.element(boundBy: 1).click()

        let reopen = app.buttons["Reopen closed tab"]
        expectTrue(reopen.waitForExistence(timeout: 5))
        reopen.click()
        expectEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")).count,
            2
        )
    }

    func testGitStatusPillOpensRepositoryInspector() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-git-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["init", "--initial-branch=main", folder.path]
        git.standardOutput = FileHandle.nullDevice
        git.standardError = FileHandle.nullDevice
        try git.run()
        git.waitUntilExit()
        expectEqual(git.terminationStatus, 0)

        try "untracked".write(
            to: folder.appendingPathComponent("untracked.txt"),
            atomically: true,
            encoding: .utf8
        )

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()

        let gitPill = app.buttons["git.status.pill"]
        expectTrue(gitPill.waitForExistence(timeout: 15))
        gitPill.click()
        expectTrue(app.staticTexts["Git"].waitForExistence(timeout: 5))
        expectTrue(app.buttons["Refresh Git status"].exists)
    }

    func testControlTabShortcutsCycleInBothDirections() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.buttons["New tab"].click()
        app.buttons["Tab switcher"].click()

        let tabs = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        expectEqual(tabs.count, 2)
        let firstID = tabs.element(boundBy: 0).identifier
        let secondID = tabs.element(boundBy: 1).identifier
        expectEqual(app.buttons[secondID].value as? String, "Selected")

        app.typeKey(.tab, modifierFlags: .control)
        expectEqual(app.buttons[firstID].value as? String, "Selected")

        app.typeKey(.tab, modifierFlags: [.control, .shift])
        expectEqual(app.buttons[secondID].value as? String, "Selected")
    }

    func testTabContextMenuReordersWithoutChangingSelection() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.buttons["New tab"].click()
        app.buttons["Tab switcher"].click()

        let tabs = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        expectEqual(tabs.count, 2)
        let firstID = tabs.element(boundBy: 0).identifier
        let secondID = tabs.element(boundBy: 1).identifier

        app.buttons[secondID].rightClick()
        let moveLeft = app.menuItems["Move Tab Left"]
        expectTrue(moveLeft.waitForExistence(timeout: 5))
        moveLeft.click()

        let reordered = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        expectEqual(reordered.element(boundBy: 0).identifier, secondID)
        expectEqual(reordered.element(boundBy: 1).identifier, firstID)
        expectEqual(app.buttons[secondID].value as? String, "Selected")
    }

    func testQuickOpenKeyboardFlowFiltersNavigatesAndDismisses() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-quick-open-ui-\(UUID().uuidString)", isDirectory: true)
        let sources = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        temporaryFolder = root
        try Data("build/\nignored.txt\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
        try Data("struct QuickOpenPanel {}\n".utf8)
            .write(to: sources.appendingPathComponent("QuickOpenPanel.swift"))
        try Data("struct OtherType {}\n".utf8)
            .write(to: sources.appendingPathComponent("OtherType.swift"))

        func runGit(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = root
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            expectEqual(process.terminationStatus, 0, "Git fixture command failed: \(arguments)")
        }
        try runGit(["init", "--quiet", "--initial-branch=main"])
        try runGit(["config", "user.name", "RBWM UI Test"])
        try runGit(["config", "user.email", "rbwm-ui@example.invalid"])
        try runGit(["add", "--", ".gitignore", "Sources/QuickOpenPanel.swift", "Sources/OtherType.swift"])
        try runGit(["commit", "--quiet", "-m", "Quick Open fixture"])

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmStartFolder", root.path]
        app.launch()
        expectTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("p", modifierFlags: [.command, .shift])

        let query = app.textFields["quickOpen.query"]
        expectTrue(query.waitForExistence(timeout: 10))
        query.click()
        query.typeText("qop")
        let result = app.buttons["quickOpen.result.0"]
        expectTrue(result.waitForExistence(timeout: 10))
        expectTrue(result.label.localizedCaseInsensitiveContains("QuickOpenPanel.swift"))
        expectFalse(app.buttons["quickOpen.result.1"].exists)

        query.typeKey(.downArrow, modifierFlags: [])
        query.typeKey(.return, modifierFlags: [])
        expectTrue(query.waitForNonExistence(timeout: 5))

        app.typeKey("p", modifierFlags: [.command, .shift])
        expectTrue(query.waitForExistence(timeout: 10))
        query.typeKey(.escape, modifierFlags: [])
        expectTrue(query.waitForNonExistence(timeout: 5))
    }

    func testCorruptSessionRecoveryNoticeExportsUntouchedJSON() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-recovery-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        temporaryFolder = root

        let sessionID = "recovery-ui-\(UUID().uuidString)"
        let fixture = root.appendingPathComponent("future-session.json")
        let exported = root.appendingPathComponent("recovery-export.json")
        let original = Data(
            #"{"version":99,"tabs":[],"selectedTabIndex":0,"recentlyClosed":[],"futureField":{"bytes":[1,2,3]}}"#.utf8
        )
        try original.write(to: fixture)

        let app = XCUIApplication()
        app.launchArguments = [
            "-rbwmTestSessionID", sessionID,
            "-rbwmTestSessionFixture", fixture.path,
            "-rbwmTestRecoveryExportPath", exported.path
        ]
        app.launch()

        let exportButton = app.buttons["store.notice.exportRecovery"]
        expectTrue(exportButton.waitForExistence(timeout: 15))
        expectTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "newer version")
        ).firstMatch.exists || app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "recovery copy")
        ).firstMatch.exists)

        exportButton.click()
        expectTrue(FileManager.default.fileExists(atPath: exported.path))
        expectEqual(try Data(contentsOf: exported), original)
        expectEqual(try Data(contentsOf: fixture), original)
    }

    func testTabOrderAndSelectionRestoreAfterRelaunch() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-tab-relaunch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        temporaryFolder = root
        let sessionID = "tab-relaunch-\(UUID().uuidString)"

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmTestSessionID", sessionID, "-rbwmStartFolder", root.path]
        app.launch()
        assertExists(app.windows.firstMatch)

        app.buttons["New tab"].click()
        app.buttons["Tab switcher"].click()
        let tabs = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        let initialTabCount = tabs.count
        expectEqual(initialTabCount, 2)
        let firstID = tabs.element(boundBy: 0).identifier
        let secondID = tabs.element(boundBy: 1).identifier
        let selectedBeforeMove = app.buttons[secondID].value as? String
        expectEqual(selectedBeforeMove, "Selected")

        app.buttons[secondID].rightClick()
        let moveLeft = app.menuItems["Move Tab Left"]
        assertExists(moveLeft, timeout: 5)
        moveLeft.click()
        let reordered = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        let reorderedFirstID = reordered.element(boundBy: 0).identifier
        expectEqual(reorderedFirstID, secondID)
        let selectedAfterMove = app.buttons[secondID].value as? String
        expectEqual(selectedAfterMove, "Selected")

        app.terminate()

        let relaunched = XCUIApplication()
        relaunched.launchArguments = ["-rbwmTestSessionID", sessionID]
        relaunched.launch()
        assertExists(relaunched.windows.firstMatch)
        relaunched.buttons["Tab switcher"].click()

        let restored = relaunched.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        let restoredTabCount = restored.count
        expectEqual(restoredTabCount, 2)
        let restoredFirstID = restored.element(boundBy: 0).identifier
        expectEqual(restoredFirstID, secondID)
        let restoredSecondID = restored.element(boundBy: 1).identifier
        expectEqual(restoredSecondID, firstID)
        let restoredSelection = relaunched.buttons[secondID].value as? String
        expectEqual(restoredSelection, "Selected")
    }

    func testWorkspaceCanBeSavedAndRestoredFromOptionsPanel() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let newTab = app.buttons["New tab"]
        assertExists(newTab)
        newTab.click()
        let firstWorkspaceTabCount = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        ).count
        expectEqual(firstWorkspaceTabCount, 2)

        app.buttons["more.options"].click()
        let workspaces = app.buttons["options.workspaces"]
        assertExists(workspaces, timeout: 5)
        workspaces.click()
        let saveWorkspace = app.menuItems["Save Current Workspace…"]
        assertExists(saveWorkspace, timeout: 5)
        saveWorkspace.click()

        let nameField = app.textFields["workspace.name"]
        assertExists(nameField, timeout: 5)
        nameField.click()
        app.typeKey("a", modifierFlags: .command)
        nameField.typeText("UI Research Workspace")
        app.buttons["Save"].click()

        assertExists(app.buttons["more.options"], timeout: 5)
        app.buttons["more.options"].click()
        newTab.click()
        let thirdWorkspaceTabCount = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        ).count
        expectEqual(thirdWorkspaceTabCount, 3)

        app.buttons["more.options"].click()
        workspaces.click()
        let restoreWorkspace = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "UI Research Workspace")
        ).firstMatch
        assertExists(restoreWorkspace, timeout: 5)
        restoreWorkspace.click()

        let didRestoreTwoTabs = waitForTabCount(app, expected: 2, timeout: 10)
        expectTrue(didRestoreTwoTabs)
    }

    func testSearchWindowExposesRecentSearchHistory() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.buttons["Search files"].click()

        let query = app.textFields["search.window.query"]
        assertExists(query)
        let token = "history-ui-\(UUID().uuidString)"
        query.click()
        query.typeText(token)

        let historyButton = app.buttons["search.history"]
        assertExists(historyButton, timeout: 5)
        historyButton.click()
        let recentQuery = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", token)
        ).firstMatch
        assertExists(recentQuery)
    }

    func testSettingsInfoExposesPrivacySafeDiagnosticsExport() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.typeKey(",", modifierFlags: .command)
        let exportButton = app.buttons["settings.diagnostics.export"]
        assertExists(exportButton)
        let exportEnabled = exportButton.isEnabled
        expectTrue(exportEnabled)
    }

    func testSettingsAboutNavigationOpensProductInformation() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.typeKey(",", modifierFlags: .command)

        let aboutButton = app.buttons["settings.nav.about"]
        assertExists(aboutButton)
        aboutButton.click()

        assertExists(app.otherElements["settings.detail.about"])
        assertExists(app.staticTexts["Browse and organize"])
        assertExists(app.staticTexts["Manage files with safeguards"])
    }

}
