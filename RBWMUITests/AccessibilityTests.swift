import Foundation
import XCTest

/// Accessibility-facing controls must expose stable labels and identifiers to assistive technology.
final class AccessibilityTests: XCTestCase {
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
            .appendingPathComponent("rbwm-accessibility-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolder = folder
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()
    }

    func testToolbarExposesDescriptiveLabels() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        XCTAssertTrue(app.buttons["Toggle sidebar"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Get Info"].exists)
        XCTAssertTrue(app.buttons["Quick Actions"].exists)
        XCTAssertTrue(app.buttons["Search files"].exists)
        XCTAssertTrue(app.buttons["Open Dual Pane"].exists)
        XCTAssertTrue(app.buttons["Find Duplicates"].exists)
    }

    func testDuplicateScanShowsReadOnlyResults() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        let folder = try XCTUnwrap(temporaryFolder)
        let first = folder.appendingPathComponent("first.txt")
        let second = folder.appendingPathComponent("second.txt")
        try Data("same content".utf8).write(to: first)
        try Data("same content".utf8).write(to: second)

        app.buttons["Find Duplicates"].click()
        XCTAssertTrue(app.staticTexts["Duplicate Files"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["2 identical files"].waitForExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: first), Data("same content".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("same content".utf8))
    }

    func testDualPaneHasDistinctAccessibleRegions() throws {
        let app = XCUIApplication()
        launchInTemporaryFolder(app)

        app.buttons["Open Dual Pane"].click()
        XCTAssertTrue(app.descendants(matching: .any)["content.pane.primary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["content.pane.secondary"].waitForExistence(timeout: 5))

        app.buttons["Close Dual Pane"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["content.pane.secondary"].waitForNonExistence(timeout: 5))
    }

    func testInspectorAndActivityHistoryHaveStableIdentifiers() throws {
        let app = XCUIApplication()
        launchInTemporaryFolder(app)

        app.buttons["Get Info"].click()
        XCTAssertTrue(app.descendants(matching: .any)["inspector.details"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["inspector.metadata.heading"].waitForExistence(timeout: 10))

        app.buttons["Quick Actions"].click()
        let viewAll = app.buttons["activity.openHistory"]
        XCTAssertTrue(viewAll.waitForExistence(timeout: 5))
        viewAll.click()

        XCTAssertTrue(app.staticTexts["Activity History"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["activity.search"].exists)
        XCTAssertTrue(app.buttons["activity.export"].exists)
    }
}
