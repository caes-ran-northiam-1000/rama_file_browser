import Foundation

struct QuickActionService: Sendable {
    func run(_ action: QuickAction, selectedURLs: [URL], workingDirectory: URL?) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", action.command]
            process.currentDirectoryURL = workingDirectory
            var environment = ProcessInfo.processInfo.environment
            let selectedPaths = selectedURLs.map(\.path)
            let selectedPathsJSON = try JSONEncoder().encode(selectedPaths)
            environment["RBWM_SELECTED_PATHS"] = selectedPaths.joined(separator: "\n")
            environment["RBWM_SELECTED_PATHS_JSON"] = String(bytes: selectedPathsJSON, encoding: .utf8) ?? "[]"
            environment["RBWM_SELECTED_COUNT"] = String(selectedURLs.count)
            environment["GIT_TERMINAL_PROMPT"] = "0"
            process.environment = environment
            let outputPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = outputPipe
            try process.run()
            let data = Self.readTail(outputPipe.fileHandleForReading, maximumBytes: 24_000)
            process.waitUntilExit()
            let output = String(bytes: data, encoding: .utf8) ?? ""
            guard process.terminationStatus == 0 else {
                throw QuickActionError.commandFailed(action.name, process.terminationStatus, output)
            }
            return output
        }.value
    }

    /// Keeps only the most recent output while draining the pipe to avoid unbounded memory use.
    private static func readTail(_ handle: FileHandle, maximumBytes: Int) -> Data {
        var retained = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { return retained }
            retained.append(chunk)
            if retained.count > maximumBytes {
                retained.removeFirst(retained.count - maximumBytes)
            }
        }
    }
}

enum QuickActionError: Error, LocalizedError, Sendable {
    case commandFailed(String, Int32, String)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let name, let status, let output):
            let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty ? "\(name) failed with exit status \(status)." : "\(name) failed (\(status)): \(detail)"
        }
    }
}
