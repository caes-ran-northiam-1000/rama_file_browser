import XCTest
@testable import RBWM

/// Custom actions receive selected paths through the environment, not shell interpolation.
final class QuickActionServiceTests: XCTestCase {
    func testSelectedPathsArePassedThroughEnvironment() async throws {
        let firstURL = URL(fileURLWithPath: "/tmp/a file.txt")
        let secondURL = URL(fileURLWithPath: "/tmp/second.txt")
        let action = QuickAction(id: UUID(), name: "Print selection", command: "print -r -- $RBWM_SELECTED_COUNT; print -r -- $RBWM_SELECTED_PATHS")

        let output = try await QuickActionService().run(
            action,
            selectedURLs: [firstURL, secondURL],
            workingDirectory: FileManager.default.temporaryDirectory
        )

        XCTAssertTrue(output.contains("2"))
        XCTAssertTrue(output.contains(firstURL.path))
        XCTAssertTrue(output.contains(secondURL.path))
    }

    func testSelectedPathsAreAlsoPassedAsJSON() async throws {
        let paths = [
            URL(fileURLWithPath: "/tmp/a file.txt"),
            URL(fileURLWithPath: "/tmp/a\"quoted\" file.txt")
        ]
        let action = QuickAction(
            id: UUID(),
            name: "Print JSON selection",
            command: "print -r -- \"$RBWM_SELECTED_PATHS_JSON\""
        )

        let output = try await QuickActionService().run(
            action,
            selectedURLs: paths,
            workingDirectory: FileManager.default.temporaryDirectory
        )
        let decoded = try JSONDecoder().decode(
            [String].self,
            from: Data(output.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        )
        XCTAssertEqual(decoded, paths.map(\.path))
    }

    func testWorkingDirectoryIsUsed() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-quick-action-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let action = QuickAction(id: UUID(), name: "Print working directory", command: "pwd")

        let output = try await QuickActionService().run(action, selectedURLs: [], workingDirectory: folder)
        let actual = URL(
            fileURLWithPath: output.trimmingCharacters(in: .whitespacesAndNewlines)
        ).resolvingSymlinksInPath().standardizedFileURL.path
        XCTAssertEqual(actual, folder.resolvingSymlinksInPath().standardizedFileURL.path)
    }

    func testNonzeroExitIncludesCommandNameAndStatus() async throws {
        let action = QuickAction(id: UUID(), name: "Failing action", command: "exit 7")
        do {
            _ = try await QuickActionService().run(action, selectedURLs: [], workingDirectory: nil)
            XCTFail("Expected nonzero command to fail")
        } catch let error as QuickActionError {
            guard case .commandFailed(let name, let status, _) = error else {
                XCTFail("Unexpected QuickActionError")
                return
            }
            XCTAssertEqual(name, "Failing action")
            XCTAssertEqual(status, 7)
        }
    }
}
