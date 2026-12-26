import Foundation

struct GitWorktree: Identifiable, Equatable, Sendable {
    let path: URL
    let head: String?
    let branch: String?
    let isDetached: Bool
    let isBare: Bool
    let isLocked: Bool
    let lockReason: String?
    var id: String { path.standardizedFileURL.path }
}

enum GitWorktreeError: LocalizedError, Equatable {
    case invalidPath
    case activeWorktree
    case dirtyWorktree
    case missingWorktree

    var errorDescription: String? {
        switch self {
        case .invalidPath: "Choose a new, non-empty worktree path."
        case .activeWorktree: "The currently active worktree cannot be removed here."
        case .dirtyWorktree: "This worktree has uncommitted changes. Commit or discard them before removing it."
        case .missingWorktree: "The selected path is not a registered Git worktree."
        }
    }
}

struct GitWorktreeService: Sendable {
    private let git = GitService()

    func list(in repository: URL, overridePath: String? = nil) async throws -> [GitWorktree] {
        Self.parse(try await git.runGitOutput(["worktree", "list", "--porcelain", "-z"], in: repository, overridePath: overridePath))
    }

    func addNewBranch(
        at path: URL,
        branch: String,
        startPoint: String = "HEAD",
        in repository: URL,
        overridePath: String? = nil
    ) async throws {
        try validateNewPath(path)
        guard !startPoint.isEmpty, !startPoint.hasPrefix("-"), !startPoint.contains(where: \.isNewline) else {
            throw GitServiceError.invalidStartPoint
        }
        try await git.validateBranchName(branch, in: repository, overridePath: overridePath)
        try await git.runGit(["worktree", "add", "-b", branch, "--", path.path, startPoint], in: repository, overridePath: overridePath)
    }

    func addExistingBranch(
        at path: URL,
        branch: String,
        in repository: URL,
        overridePath: String? = nil
    ) async throws {
        try validateNewPath(path)
        guard !branch.isEmpty, !branch.hasPrefix("-"), !branch.contains(where: \.isNewline) else {
            throw GitServiceError.invalidStartPoint
        }
        try await git.runGit(["worktree", "add", "--", path.path, branch], in: repository, overridePath: overridePath)
    }

    func remove(
        at path: URL,
        activeWorktree: URL,
        in repository: URL,
        overridePath: String? = nil
    ) async throws {
        let target = path.standardizedFileURL.resolvingSymlinksInPath()
        let active = activeWorktree.standardizedFileURL.resolvingSymlinksInPath()
        guard target != active else { throw GitWorktreeError.activeWorktree }
        let worktrees = try await list(in: repository, overridePath: overridePath)
        guard worktrees.contains(where: {
            $0.path.standardizedFileURL.resolvingSymlinksInPath() == target
        }) else { throw GitWorktreeError.missingWorktree }

        let status = try await git.runGitOutput(
            ["status", "--porcelain=v1", "--untracked-files=all", "--ignored=matching", "-z"],
            in: target,
            overridePath: overridePath
        )
        guard status.isEmpty else { throw GitWorktreeError.dirtyWorktree }
        try await git.runGit(["worktree", "remove", "--", target.path], in: repository, overridePath: overridePath)
        try await git.runGit(["worktree", "prune"], in: repository, overridePath: overridePath)
    }

    static func parse(_ output: String) -> [GitWorktree] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var records: [[String]] = []
        var current: [String] = []
        for field in fields {
            if field.isEmpty {
                if !current.isEmpty { records.append(current) }
                current = []
            } else {
                current.append(field)
            }
        }
        if !current.isEmpty { records.append(current) }
        return records.compactMap { record in
            guard let pathField = record.first(where: { $0.hasPrefix("worktree ") }) else { return nil }
            let path = String(pathField.dropFirst("worktree ".count))
            guard !path.isEmpty else { return nil }
            let head = record.first(where: { $0.hasPrefix("HEAD ") }).map {
                String($0.dropFirst("HEAD ".count))
            }
            let branchRef = record.first(where: { $0.hasPrefix("branch ") }).map {
                String($0.dropFirst("branch ".count))
            }
            let lock = record.first(where: { $0 == "locked" || $0.hasPrefix("locked ") })
            let reason = lock.flatMap { $0 == "locked" ? nil : String($0.dropFirst("locked ".count)) }
            return GitWorktree(
                path: URL(fileURLWithPath: path, isDirectory: true),
                head: head,
                branch: branchRef?.replacingOccurrences(of: "refs/heads/", with: ""),
                isDetached: record.contains("detached"),
                isBare: record.contains("bare"),
                isLocked: lock != nil,
                lockReason: reason
            )
        }
    }

    private func validateNewPath(_ path: URL) throws {
        let value = path.path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value != "/", !FileManager.default.fileExists(atPath: path.path) else {
            throw GitWorktreeError.invalidPath
        }
    }
}
