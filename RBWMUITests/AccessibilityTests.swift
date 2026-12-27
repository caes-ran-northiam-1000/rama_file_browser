import Foundation
import XCTest

/// Accessibility-facing controls must expose stable labels and identifiers to assistive technology.
@MainActor
final class AccessibilityTests: XCTestCase {
    private func expectTrue(
        _ actual: Bool,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(actual, message, file: file, line: line)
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
            .appendingPathComponent("rbwm-accessibility-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolder = folder
        app.launchArguments = ["-rbwmStartFolder", folder.path]
        app.launch()
    }

    func testToolbarExposesDescriptiveLabels() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        expectTrue(app.buttons["Toggle sidebar"].waitForExistence(timeout: 10))
        expectTrue(app.buttons["Get Info"].exists)
        expectTrue(app.buttons["Quick Actions"].exists)
        expectTrue(app.buttons["Search files"].exists)
        expectTrue(app.buttons["Open folder in Terminal"].exists)
    }

    func testTerminalFolderButtonHasExplicitAccessibleName() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)
        expectTrue(app.buttons["Open folder in Terminal"].waitForExistence(timeout: 10))
    }

    func testInspectorAndActivityHistoryHaveStableIdentifiers() throws {
        let app = XCUIApplication()
        try launchInTemporaryFolder(app)

        app.buttons["Get Info"].click()
        expectTrue(app.descendants(matching: .any)["inspector.details"].waitForExistence(timeout: 5))
        expectTrue(app.staticTexts["inspector.metadata.heading"].waitForExistence(timeout: 10))

        app.buttons["Quick Actions"].click()
        let viewAll = app.buttons["activity.openHistory"]
        expectTrue(viewAll.waitForExistence(timeout: 5))
        viewAll.click()

        expectTrue(app.staticTexts["Activity History"].waitForExistence(timeout: 5))
        expectTrue(app.textFields["activity.search"].exists)
        expectTrue(app.buttons["activity.export"].exists)
    }
}
