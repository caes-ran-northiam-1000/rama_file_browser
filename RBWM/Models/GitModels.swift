import Foundation

/// The change kinds reported by `git status --porcelain=v2` (brief §8.4).
enum GitChange: String, Codable, Sendable { case modified, added, deleted, renamed, typeChanged }

/// One path in the repository. A file can be staged and modified at once,
/// so index and worktree changes are kept separately.
struct GitEntry: Identifiable, Codable, Hashable, Sendable {
    var id: String { path }
    let path: String           // relative to the repository root
    let index: GitChange?      // staged change
    let worktree: GitChange?   // unstaged change
    let isUntracked: Bool
    let isConflicted: Bool
    let isUnpushed: Bool       // in a commit not yet on the upstream (✓✓)
    let modifiedDate: Date?
}

/// Pill color in the tab bar (design part 6, D3).
enum GitPillState: String, Codable, Sendable { case clean, changes, conflicts }

/// Repository status for one root. Parsing lives in GitService.
struct GitStatus: Equatable, Sendable {
    let root: URL
    let repoName: String
    let branch: String?        // nil when detached
    let shortHead: String?     // short commit shown when detached
    let upstream: String?      // e.g. origin/main
    let ahead: Int
    let behind: Int
    let entries: [GitEntry]
    var unpushedPaths: Set<String> = []
    private let entriesByPath: [String: GitEntry]

    init(
        root: URL,
        repoName: String,
        branch: String?,
        shortHead: String?,
        upstream: String?,
        ahead: Int,
        behind: Int,
        entries: [GitEntry],
        unpushedPaths: Set<String> = []
    ) {
        self.root = root
        self.repoName = repoName
        self.branch = branch
        self.shortHead = shortHead
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.entries = entries
        self.unpushedPaths = unpushedPaths
        self.entriesByPath = Dictionary(entries.map { ($0.path, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    /// Conflicts give red. Working-tree changes or outgoing commits give orange.
    var pillState: GitPillState {
        if entries.contains(where: \.isConflicted) { return .conflicts }
        if !entries.isEmpty || ahead > 0 { return .changes }
        return .clean
    }
}

struct GitBranch: Identifiable, Hashable, Sendable {
    let fullName: String
    let name: String
    let objectID: String
    let upstream: String?
    let ahead: Int
    let behind: Int
    let isCurrent: Bool
    let subject: String

    var id: String { fullName }
    var isRemote: Bool { fullName.hasPrefix("refs/remotes/") }
}

struct GitCommit: Identifiable, Codable, Hashable, Sendable {
    let hash: String
    let shortHash: String
    let authorName: String
    let authorEmail: String
    let authoredAt: String
    let subject: String
    let body: String

    var id: String { hash }
}

struct GitBranchComparison: Identifiable, Hashable, Sendable {
    let branchName: String
    let ahead: Int
    let behind: Int

    var id: String { branchName }
}

/// Counts shown on a folder card, e.g. "✓ 2 modified" (design part 3).
/// Priority: conflicted > modified > deleted > new > staged > unpushed.
struct GitFolderSummary: Equatable, Sendable {
    var modified = 0
    var new = 0
    var deleted = 0
    var staged = 0
    var unpushed = 0
    var conflicted = 0
}

extension GitFolderSummary {
    /// The single line shown on a folder card. Highest priority first (design part 3):
    /// conflicted > modified > deleted > new > staged > unpushed. The Git panel uses the same rule.
    var headline: String? {
        if conflicted > 0 { return "⚠ \(conflicted) conflicted" }
        if modified > 0 { return "✓ \(modified) modified" }
        if deleted > 0 { return "− \(deleted) deleted" }
        if new > 0 { return "+ \(new) new" }
        if staged > 0 { return "→ \(staged) staged" }
        if unpushed > 0 { return "✓✓ \(unpushed) unpushed" }
        return nil
    }
}

extension GitStatus {
    func entry(for url: URL) -> GitEntry? {
        let rootPath = root.standardizedFileURL.path
        let itemPath = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard itemPath.hasPrefix(prefix), itemPath != rootPath else { return nil }
        let relativePath = String(itemPath.dropFirst(prefix.count))
        return entriesByPath[relativePath]
    }

    func isUnpushed(_ url: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let itemPath = url.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard itemPath.hasPrefix(prefix), itemPath != rootPath else { return false }
        let relativePath = String(itemPath.dropFirst(prefix.count))
        return unpushedPaths.contains(relativePath)
    }

    func folderSummary(for directory: URL) -> GitFolderSummary? {
        let directoryPath = directory.standardizedFileURL.path
        let repoPath = root.standardizedFileURL.path
        let repoPrefix = repoPath.hasSuffix("/") ? repoPath : repoPath + "/"
        guard directoryPath == repoPath || directoryPath.hasPrefix(repoPrefix) else { return nil }
        let relativeDirectory = directoryPath == repoPath ? "" : String(directoryPath.dropFirst(repoPrefix.count))
        let prefix = relativeDirectory.isEmpty ? "" : relativeDirectory + "/"
        let descendants = entries.filter { prefix.isEmpty || $0.path.hasPrefix(prefix) }
        let unpushed = unpushedPaths.filter { prefix.isEmpty || $0.hasPrefix(prefix) }
        guard !descendants.isEmpty || !unpushed.isEmpty else { return nil }
        var summary = GitFolderSummary()
        summary.unpushed = unpushed.count
        for entry in descendants {
            if entry.isConflicted { summary.conflicted += 1 }
            if entry.isUntracked || entry.index == .added || entry.worktree == .added { summary.new += 1 }
            if entry.index == .deleted || entry.worktree == .deleted { summary.deleted += 1 }
            if entry.index == .modified || entry.worktree == .modified || entry.index == .renamed || entry.worktree == .renamed {
                summary.modified += 1
            }
            if entry.index != nil { summary.staged += 1 }
            if entry.isUnpushed && !unpushed.contains(entry.path) { summary.unpushed += 1 }
        }
        return summary
    }
}
