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
        XCTAssertTrue(app.buttons["Open folder in Terminal"].exists)
    }

    func testTerminalFolderButtonHasExplicitAccessibleName() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        XCTAssertTrue(app.buttons["Open folder in Terminal"].waitForExistence(timeout: 10))
    }

    func testInspectorAndActivityHistoryHaveStableIdentifiers() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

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
