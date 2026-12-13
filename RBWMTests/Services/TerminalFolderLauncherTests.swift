import XCTest
@testable import RBWM

final class TerminalFolderLauncherTests: XCTestCase {
    func testArgumentsKeepFolderPathAsSingleArgument() {
        let folder = URL(fileURLWithPath: "/tmp/Rama Projects/Current Folder", isDirectory: true)
        XCTAssertEqual(
            TerminalFolderLauncher.arguments(for: folder),
            ["-a", "Terminal", "/tmp/Rama Projects/Current Folder"]
        )
    }

    func testRejectsAFileInsteadOfLaunchingTerminal() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-terminal-test-\(UUID().uuidString).txt")
        try Data("not a folder".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        do {
            try await TerminalFolderLauncher().openFolder(at: file)
            XCTFail("A regular file must not be treated as a working directory.")
        } catch is TerminalFolderLauncherError {
            // Expected: validation occurs before /usr/bin/open is invoked.
        }
    }
}
