import XCTest

/// Launch and basic navigation (brief §16). Runs against the built app.
final class SmokeTests: XCTestCase {

    private var temporaryFolder: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        if let temporaryFolder {
            try? FileManager.default.removeItem(at: temporaryFolder)
        }
    }

    private func launchInTemporaryFolder(_ app: XCUIApplication) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolder = folder
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()
    }

    @MainActor
    private func assertExists(
        _ element: XCUIElement,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let exists = element.waitForExistence(timeout: timeout)
        XCTAssertTrue(exists, "Expected UI element to appear.", file: file, line: line)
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
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10))
        XCTAssertEqual(mainWindow.title, "Rama File Browser")
    }

    func testSidebarToggleHidesAndShowsSidebar() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let toggle = app.buttons["Toggle sidebar"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let sidebar = app.descendants(matching: .any)["sidebar"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5), "Sidebar should be visible at launch")

        toggle.click()
        XCTAssertTrue(sidebar.waitForNonExistence(timeout: 3), "Sidebar should hide after toggling")

        toggle.click()
        XCTAssertTrue(sidebar.waitForExistence(timeout: 3), "Sidebar should show again after toggling")
    }

    func testSidebarDividerResizesSidebar() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let sidebar = app.descendants(matching: .any)["sidebar"]
        let resizeHandle = app.buttons["Resize pane"].firstMatch
        XCTAssertTrue(sidebar.waitForExistence(timeout: 10))
        XCTAssertTrue(resizeHandle.waitForExistence(timeout: 5))
        let initialWidth = sidebar.frame.width

        let start = resizeHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let destination = start.withOffset(CGVector(dx: 50, dy: 0))
        start.press(forDuration: 0.1, thenDragTo: destination)

        XCTAssertGreaterThan(sidebar.frame.width, initialWidth)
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
        XCTAssertFalse(hiddenItem.exists)

        app.buttons["Show hidden files"].click()
        XCTAssertTrue(app.buttons["Hide hidden files"].waitForExistence(timeout: 5))
        XCTAssertTrue(hiddenItem.waitForExistence(timeout: 10))
        app.buttons["Hide hidden files"].click()
        XCTAssertTrue(hiddenItem.waitForNonExistence(timeout: 10))
    }

    func testNewTabAddsATab() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        let newTab = app.buttons["New tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 10))
        newTab.click()
        app.buttons["Tab switcher"].click()
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "Close tab").count, 2)
    }

    func testSearchButtonOpensDedicatedSearchWindow() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let searchButton = app.buttons["Search files"]
        XCTAssertTrue(searchButton.waitForExistence(timeout: 10))
        searchButton.click()

        let searchWindow = app.windows.matching(
            NSPredicate(format: "title CONTAINS %@", "Search")
        ).firstMatch
        XCTAssertTrue(searchWindow.waitForExistence(timeout: 5))
        let searchField = searchWindow.textFields["search.window.query"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.click()
        searchField.typeText("report")
        XCTAssertEqual(searchField.value as? String, "report")
    }

    func testMoreOptionsButtonOpensOptionsPanel() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let moreOptions = app.buttons["more.options"]
        XCTAssertTrue(moreOptions.waitForExistence(timeout: 10))
        moreOptions.click()

        XCTAssertTrue(app.descendants(matching: .any)["options.panel"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Refresh"].exists)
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
        XCTAssertTrue(folderCard.waitForExistence(timeout: 10))
        folderCard.doubleClick()

        let back = app.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.click()
        XCTAssertTrue(app.descendants(matching: .any)["child, Folder"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        app.typeKey("-", modifierFlags: .command)
        let originalFrame = folder.frame

        app.typeKey("+", modifierFlags: .command)
        let grows = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in folder.frame.width > originalFrame.width },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [grows], timeout: 5), .completed)

        app.typeKey("-", modifierFlags: .command)
        let shrinks = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in abs(folder.frame.width - originalFrame.width) < 1 },
            object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shrinks], timeout: 5), .completed)
    }
    func testTabDropdownCanSwitchAndCloseTabs() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let newTab = app.buttons["New tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 10))
        newTab.click()

        let switcher = app.buttons["Tab switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 5))
        switcher.click()
        let openTabs = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tab.open."))
        XCTAssertEqual(openTabs.count, 2)
        openTabs.element(boundBy: 0).click()
        switcher.click()
        XCTAssertEqual(openTabs.element(boundBy: 0).value as? String, "Selected")

        let closeTabs = app.buttons.matching(identifier: "Close tab")
        XCTAssertEqual(closeTabs.count, 2)
        closeTabs.element(boundBy: 1).click()
        XCTAssertEqual(openTabs.count, 1)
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

        XCTAssertTrue(app.descendants(matching: .any)["gallery.browser"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["gallery.preview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["gallery.filmstrip"].exists)
        XCTAssertTrue(app.buttons["gallery.open"].exists)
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
        XCTAssertTrue(newTab.waitForExistence(timeout: 10))
        newTab.click()
        app.buttons["Tab switcher"].click()
        let closeTabs = app.buttons.matching(identifier: "Close tab")
        XCTAssertEqual(closeTabs.count, 2)
        closeTabs.element(boundBy: 1).click()

        let reopen = app.buttons["Reopen closed tab"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 5))
        reopen.click()
        XCTAssertEqual(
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
        XCTAssertEqual(git.terminationStatus, 0)

        try "untracked".write(
            to: folder.appendingPathComponent("untracked.txt"),
            atomically: true,
            encoding: .utf8
        )

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()

        let gitPill = app.buttons["git.status.pill"]
        XCTAssertTrue(gitPill.waitForExistence(timeout: 15))
        gitPill.click()
        XCTAssertTrue(app.staticTexts["Git"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Refresh Git status"].exists)
    }

    func testControlTabShortcutsCycleInBothDirections() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.buttons["New tab"].click()
        app.buttons["Tab switcher"].click()

        let tabs = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        XCTAssertEqual(tabs.count, 2)
        let firstID = tabs.element(boundBy: 0).identifier
        let secondID = tabs.element(boundBy: 1).identifier
        XCTAssertEqual(app.buttons[secondID].value as? String, "Selected")

        app.typeKey(.tab, modifierFlags: .control)
        XCTAssertEqual(app.buttons[firstID].value as? String, "Selected")

        app.typeKey(.tab, modifierFlags: [.control, .shift])
        XCTAssertEqual(app.buttons[secondID].value as? String, "Selected")
    }

    func testTabContextMenuReordersWithoutChangingSelection() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.buttons["New tab"].click()
        app.buttons["Tab switcher"].click()

        let tabs = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        XCTAssertEqual(tabs.count, 2)
        let firstID = tabs.element(boundBy: 0).identifier
        let secondID = tabs.element(boundBy: 1).identifier

        app.buttons[secondID].rightClick()
        let moveLeft = app.menuItems["Move Tab Left"]
        XCTAssertTrue(moveLeft.waitForExistence(timeout: 5))
        moveLeft.click()

        let reordered = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        XCTAssertEqual(reordered.element(boundBy: 0).identifier, secondID)
        XCTAssertEqual(reordered.element(boundBy: 1).identifier, firstID)
        XCTAssertEqual(app.buttons[secondID].value as? String, "Selected")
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
            XCTAssertEqual(process.terminationStatus, 0, "Git fixture command failed: \(arguments)")
        }
        try runGit(["init", "--quiet", "--initial-branch=main"])
        try runGit(["config", "user.name", "RBWM UI Test"])
        try runGit(["config", "user.email", "rbwm-ui@example.invalid"])
        try runGit(["add", "--", ".gitignore", "Sources/QuickOpenPanel.swift", "Sources/OtherType.swift"])
        try runGit(["commit", "--quiet", "-m", "Quick Open fixture"])

        let app = XCUIApplication()
        app.launchArguments = ["-rbwmStartFolder", root.path]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("p", modifierFlags: [.command, .shift])

        let query = app.textFields["quickOpen.query"]
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        query.click()
        query.typeText("qop")
        let result = app.buttons["quickOpen.result.0"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.localizedCaseInsensitiveContains("QuickOpenPanel.swift"))
        XCTAssertFalse(app.buttons["quickOpen.result.1"].exists)

        query.typeKey(.downArrow, modifierFlags: [])
        query.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(query.waitForNonExistence(timeout: 5))

        app.typeKey("p", modifierFlags: [.command, .shift])
        XCTAssertTrue(query.waitForExistence(timeout: 10))
        query.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(query.waitForNonExistence(timeout: 5))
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
        XCTAssertTrue(exportButton.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "newer version")
        ).firstMatch.exists || app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "recovery copy")
        ).firstMatch.exists)

        exportButton.click()
        XCTAssertTrue(FileManager.default.fileExists(atPath: exported.path))
        XCTAssertEqual(try Data(contentsOf: exported), original)
        XCTAssertEqual(try Data(contentsOf: fixture), original)
    }

    @MainActor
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
        XCTAssertEqual(initialTabCount, 2)
        let firstID = tabs.element(boundBy: 0).identifier
        let secondID = tabs.element(boundBy: 1).identifier
        let selectedBeforeMove = app.buttons[secondID].value as? String
        XCTAssertEqual(selectedBeforeMove, "Selected")

        app.buttons[secondID].rightClick()
        let moveLeft = app.menuItems["Move Tab Left"]
        assertExists(moveLeft, timeout: 5)
        moveLeft.click()
        let reordered = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        )
        let reorderedFirstID = reordered.element(boundBy: 0).identifier
        XCTAssertEqual(reorderedFirstID, secondID)
        let selectedAfterMove = app.buttons[secondID].value as? String
        XCTAssertEqual(selectedAfterMove, "Selected")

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
        XCTAssertEqual(restoredTabCount, 2)
        let restoredFirstID = restored.element(boundBy: 0).identifier
        XCTAssertEqual(restoredFirstID, secondID)
        let restoredSecondID = restored.element(boundBy: 1).identifier
        XCTAssertEqual(restoredSecondID, firstID)
        let restoredSelection = relaunched.buttons[secondID].value as? String
        XCTAssertEqual(restoredSelection, "Selected")
    }

    @MainActor
    func testWorkspaceCanBeSavedAndRestoredFromOptionsPanel() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let newTab = app.buttons["New tab"]
        assertExists(newTab)
        newTab.click()
        let firstWorkspaceTabCount = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "tab.open.")
        ).count
        XCTAssertEqual(firstWorkspaceTabCount, 2)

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
        XCTAssertEqual(thirdWorkspaceTabCount, 3)

        app.buttons["more.options"].click()
        workspaces.click()
        let restoreWorkspace = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "UI Research Workspace")
        ).firstMatch
        assertExists(restoreWorkspace, timeout: 5)
        restoreWorkspace.click()

        let didRestoreTwoTabs = waitForTabCount(app, expected: 2, timeout: 10)
        XCTAssertTrue(didRestoreTwoTabs)
    }

    @MainActor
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

    @MainActor
    func testSettingsInfoExposesPrivacySafeDiagnosticsExport() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        app.typeKey(",", modifierFlags: .command)
        let exportButton = app.buttons["settings.diagnostics.export"]
        assertExists(exportButton)
        let exportEnabled = exportButton.isEnabled
        XCTAssertTrue(exportEnabled)
    }

}
