import Foundation

/// Local Git integration. Commands are argument-array based; user paths are never shell-interpolated.
struct GitService: Sendable {
    static func locateGit(overridePath: String? = nil) -> URL? {
        let fileManager = FileManager.default
        var candidates: [String] = []
        if let overridePath, !overridePath.isEmpty { candidates.append(overridePath) }
        if let developer = developerDirectoryGit() { candidates.append(developer) }
        candidates += ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        return candidates.first { fileManager.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    func status(for directory: URL, overridePath: String? = nil) async throws -> GitStatus? {
        try await Task.detached(priority: .utility) {
            try Self.readStatus(directory, gitURL: Self.locateGit(overridePath: overridePath))
        }.value
    }

    func stage(_ relativePath: String, in root: URL, overridePath: String? = nil) async throws {
        try await runGit(["add", "--", relativePath], in: root, overridePath: overridePath)
    }

    func unstage(_ relativePath: String, in root: URL, overridePath: String? = nil) async throws {
        try await runGit(["restore", "--staged", "--", relativePath], in: root, overridePath: overridePath)
    }

    func stageAll(in root: URL, overridePath: String? = nil) async throws {
        try await runGit(["add", "--all"], in: root, overridePath: overridePath)
    }

    func discardTrackedChanges(_ relativePath: String, in root: URL, overridePath: String? = nil) async throws {
        try await runGit(["restore", "--worktree", "--", relativePath], in: root, overridePath: overridePath)
    }

    func localBranches(in root: URL, overridePath: String? = nil) async throws -> [String] {
        let output = try await runGitOutput(
            ["branch", "--format=%(refname:short)"],
            in: root,
            overridePath: overridePath
        )
        return output.split(whereSeparator: \.isNewline).map(String.init)
    }

    func remotes(in root: URL, overridePath: String? = nil) async throws -> [String] {
        let output = try await runGitOutput(["remote"], in: root, overridePath: overridePath)
        return output.split(whereSeparator: \.isNewline).map(String.init)
    }

    func checkoutBranch(_ branch: String, in root: URL, overridePath: String? = nil) async throws {
        try await runGit(["switch", branch], in: root, overridePath: overridePath)
    }

    func commit(_ message: String, in root: URL, overridePath: String? = nil) async throws {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GitServiceError.emptyCommitMessage }
        try await runGit(["commit", "-m", trimmed], in: root, overridePath: overridePath)
    }

    func pullFastForward(in root: URL, overridePath: String? = nil) async throws {
        try await runGit(
            ["pull", "--ff-only"],
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
    }

    func push(in root: URL, overridePath: String? = nil) async throws {
        try await runGit(["push"], in: root, overridePath: overridePath, authenticateWithGitHub: true)
    }

    func publishBranch(to remote: String, in root: URL, overridePath: String? = nil) async throws {
        try await runGit(
            ["push", "--set-upstream", remote, "HEAD"],
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
    }

    func runGit(
        _ arguments: [String],
        in root: URL,
        overridePath: String? = nil,
        authenticateWithGitHub: Bool = false
    ) async throws {
        _ = try await runGitOutput(
            arguments,
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: authenticateWithGitHub
        )
    }

    private func runGitOutput(
        _ arguments: [String],
        in root: URL,
        overridePath: String? = nil,
        authenticateWithGitHub: Bool = false
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard let gitURL = Self.locateGit(overridePath: overridePath) else { throw GitServiceError.gitNotFound }
            let result = try Self.execute(
                gitURL,
                arguments: arguments,
                directory: root,
                authenticateWithGitHub: authenticateWithGitHub
            )
            guard result.status == 0 else { throw GitServiceError.commandFailed(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return result.output
        }.value
    }

    private static func readStatus(_ directory: URL, gitURL: URL?) throws -> GitStatus? {
        guard let gitURL else { throw GitServiceError.gitNotFound }
        let rootResult = try execute(gitURL, arguments: ["rev-parse", "--show-toplevel"], directory: directory)
        guard rootResult.status == 0, let rootPath = rootResult.output.split(whereSeparator: \.isNewline).first else {
            return nil
        }
        let root = URL(fileURLWithPath: String(rootPath), isDirectory: true)
        let statusResult = try execute(
            gitURL,
            arguments: ["status", "--porcelain=v2", "--branch", "--untracked-files=all", "-z"],
            directory: root
        )
        guard statusResult.status == 0 else {
            throw GitServiceError.commandFailed(statusResult.output)
        }
        let initialStatus = parseStatus(statusResult.output, root: root)
        let unpushedPaths: Set<String>
        if initialStatus.ahead > 0, let upstream = initialStatus.upstream {
            let diffResult = try execute(
                gitURL,
                arguments: ["diff", "--name-only", "-z", "\(upstream)...HEAD"],
                directory: root
            )
            unpushedPaths = diffResult.status == 0
                ? Set(diffResult.output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init))
                : []
        } else {
            unpushedPaths = []
        }
        return parseStatus(statusResult.output, root: root, unpushedPaths: unpushedPaths)
    }

    private struct ParsedStatus {
        var branch: String?
        var head: String?
        var upstream: String?
        var ahead = 0
        var behind = 0
        var entries: [GitEntry] = []
    }

    static func parseStatus(
        _ output: String,
        root: URL,
        unpushedPaths: Set<String> = []
    ) -> GitStatus {
        var parsed = ParsedStatus()
        let isNULTerminated = output.contains("\0")
        let records: [String]

        if isNULTerminated {
            records = output
                .split(separator: "\0", omittingEmptySubsequences: true)
                .flatMap { record in
                    guard record.hasPrefix("# ") else { return [String(record)] }
                    var remainder = record[...]
                    var headers: [String] = []
                    while remainder.hasPrefix("# ") {
                        if let newline = remainder.firstIndex(of: "\n") {
                            headers.append(String(remainder[..<newline]))
                            remainder = remainder[remainder.index(after: newline)...]
                        } else {
                            headers.append(String(remainder))
                            remainder = remainder[remainder.endIndex...]
                        }
                    }
                    if !remainder.isEmpty { headers.append(String(remainder)) }
                    return headers
                }
        } else {
            records = output.split(whereSeparator: \.isNewline).map(String.init)
        }

        var index = 0
        while index < records.count {
            let record = records[index]
            if record.hasPrefix("# branch.") {
                updateBranchMetadata(record, parsed: &parsed)
            } else if let entry = parseEntry(
                record,
                unpushedPaths: unpushedPaths,
                isNULTerminated: isNULTerminated
            ) {
                parsed.entries.append(entry)
                // Porcelain v2 -z stores a rename's source path in the next NUL record.
                if isNULTerminated && record.hasPrefix("2 ") {
                    index += 1
                }
            }
            index += 1
        }
        return GitStatus(
            root: root,
            repoName: root.lastPathComponent,
            branch: parsed.branch,
            shortHead: parsed.head,
            upstream: parsed.upstream,
            ahead: parsed.ahead,
            behind: parsed.behind,
            entries: parsed.entries,
            unpushedPaths: unpushedPaths
        )
    }

    private static func updateBranchMetadata(_ line: String, parsed: inout ParsedStatus) {
        if line.hasPrefix("# branch.head ") {
            let value = String(line.dropFirst("# branch.head ".count))
            parsed.branch = value == "(detached)" ? nil : value
        } else if line.hasPrefix("# branch.oid ") {
            parsed.head = String(line.dropFirst("# branch.oid ".count)).prefix(8).description
        } else if line.hasPrefix("# branch.upstream ") {
            parsed.upstream = String(line.dropFirst("# branch.upstream ".count))
        } else if line.hasPrefix("# branch.ab ") {
            let values = line.split(separator: " ")
            if values.count >= 4 {
                parsed.ahead = Int(values[2].dropFirst()) ?? 0
                parsed.behind = Int(values[3].dropFirst()) ?? 0
            }
        }
    }

    private static func parseEntry(
        _ line: String,
        unpushedPaths: Set<String>,
        isNULTerminated: Bool = false
    ) -> GitEntry? {
        if line.hasPrefix("? ") {
            return GitEntry(
                path: String(line.dropFirst(2)), index: nil, worktree: .added,
                isUntracked: true, isConflicted: false, isUnpushed: false, modifiedDate: nil
            )
        }
        guard line.hasPrefix("1 ") || line.hasPrefix("2 ") || line.hasPrefix("u ") else { return nil }
        let marker = line.first ?? "1"
        let limit = marker == "1" ? 8 : (marker == "2" ? 9 : 10)
        let fields = line.split(separator: " ", maxSplits: limit, omittingEmptySubsequences: false)
        guard fields.count > 2 else { return nil }
        let statusPair = String(fields[1])
        let indexCode = statusPair.first ?? "."
        let worktreeCode = statusPair.dropFirst().first ?? "."
        let rawPath = String(fields.last ?? "")
        let path = marker == "2" && !isNULTerminated
            ? String(rawPath.split(separator: "\t", maxSplits: 1).first ?? "")
            : rawPath
        return GitEntry(
            path: path,
            index: change(for: indexCode),
            worktree: change(for: worktreeCode),
            isUntracked: false,
            isConflicted: marker == "u" || statusPair.contains("U") || statusPair == "AA" || statusPair == "DD",
            isUnpushed: unpushedPaths.contains(path),
            modifiedDate: nil
        )
    }

    private static func change(for code: Character) -> GitChange? {
        switch code {
        case "M": .modified
        case "A", "C": .added
        case "D": .deleted
        case "R": .renamed
        case "T": .typeChanged
        default: nil
        }
    }

    private static func execute(
        _ gitURL: URL,
        arguments: [String],
        directory: URL,
        authenticateWithGitHub: Bool = false
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GCM_INTERACTIVE"] = "Never"
        if authenticateWithGitHub {
            try GitHubGitAskPass.configure(environment: &environment)
        }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(bytes: data, encoding: .utf8) ?? "")
    }

    private static func developerDirectoryGit() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let developer = (String(bytes: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let path = URL(fileURLWithPath: developer).appendingPathComponent("usr/bin/git").path
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        } catch {
            return nil
        }
    }
}

enum GitServiceError: Error, LocalizedError, Sendable {
    case gitNotFound
    case emptyCommitMessage
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .gitNotFound: "Git was not found. Install Xcode Command Line Tools or set a Git path in Settings."
        case .emptyCommitMessage: "Enter a commit message before committing."
        case .commandFailed(let output): output.isEmpty ? "Git command failed." : output
        }
    }
}
