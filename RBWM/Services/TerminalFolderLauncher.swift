import Foundation

enum TerminalFolderLauncherError: LocalizedError {
    case notDirectory(URL)
    case launchFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .notDirectory(let url):
            "The current location is not an available folder: \(url.path)"
        case .launchFailed(let status):
            "Terminal could not be opened (status \(status))."
        }
    }
}

/// Opens the active browser folder in the macOS Terminal application.
/// Paths are passed as individual process arguments; no shell command is constructed.
struct TerminalFolderLauncher: Sendable {
    static func arguments(for folder: URL) -> [String] {
        ["-a", "Terminal", folder.standardizedFileURL.path]
    }

    func openFolder(at folder: URL) async throws {
        let path = folder.standardizedFileURL.path
        try await Task.detached(priority: .userInitiated) {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                throw TerminalFolderLauncherError.notDirectory(URL(fileURLWithPath: path))
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = Self.arguments(for: URL(fileURLWithPath: path, isDirectory: true))
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw TerminalFolderLauncherError.launchFailed(process.terminationStatus)
            }
        }.value
    }
}
