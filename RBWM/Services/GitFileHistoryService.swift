import Foundation

struct GitBlameLine: Identifiable, Equatable, Sendable {
    let commitHash: String
    let originalLine: Int
    let finalLine: Int
    let author: String
    let authorEmail: String
    let authoredAt: Date?
    let summary: String
    let content: String
    var id: Int { finalLine }
}

enum GitFileHistoryError: LocalizedError, Equatable {
    case invalidPath
    case notTracked(String)
    case invalidBlameOutput

    var errorDescription: String? {
        switch self {
        case .invalidPath: "Choose a repository-relative file path."
        case .notTracked(let path): "Git history is unavailable for an untracked file: \(path)"
        case .invalidBlameOutput: "Git returned an invalid blame response."
        }
    }
}

private struct GitBlameHeader {
    let hash: String
    let original: Int
    let final: Int
}

struct GitFileHistoryService: Sendable {
    private let git = GitService()

    func history(
        for relativePath: String,
        in repository: URL,
        limit: Int = 50,
        skip: Int = 0,
        overridePath: String? = nil
    ) async throws -> [GitCommit] {
        try validate(relativePath)
        let output = try await git.runGitOutput(
            [
                "log", "--follow", "--max-count=\(max(1, min(limit, 500)))",
                "--skip=\(max(0, skip))", "-z",
                "--format=%H%x00%h%x00%an%x00%ae%x00%aI%x00%s%x00%b",
                "HEAD", "--", relativePath
            ],
            in: repository,
            overridePath: overridePath
        )
        return GitService.parseCommitHistory(output)
    }

    func blame(
        for relativePath: String,
        lineRange: ClosedRange<Int>? = nil,
        in repository: URL,
        overridePath: String? = nil
    ) async throws -> [GitBlameLine] {
        try validate(relativePath)
        guard lineRange.map({ $0.lowerBound > 0 && $0.upperBound >= $0.lowerBound }) ?? true else {
            throw GitFileHistoryError.invalidPath
        }
        do {
            _ = try await git.runGitOutput(
                ["ls-files", "--error-unmatch", "--", relativePath],
                in: repository,
                overridePath: overridePath
            )
        } catch {
            throw GitFileHistoryError.notTracked(relativePath)
        }
        var arguments = ["blame", "--line-porcelain"]
        if let lineRange { arguments += ["-L", "\(lineRange.lowerBound),\(lineRange.upperBound)"] }
        arguments += ["--", relativePath]
        let output = try await git.runGitOutput(arguments, in: repository, overridePath: overridePath)
        return try Self.parseBlame(output)
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func parseBlame(_ output: String) throws -> [GitBlameLine] {
        struct PendingLine {
            let hash: String
            let original: Int
            let final: Int
            var author = ""
            var email = ""
            var timestamp: Date?
            var summary = ""
        }
        var pending: PendingLine?
        var result: [GitBlameLine] = []

        for line in output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("\t") {
                guard let current = pending else { throw GitFileHistoryError.invalidBlameOutput }
                result.append(
                    GitBlameLine(
                        commitHash: current.hash,
                        originalLine: current.original,
                        finalLine: current.final,
                        author: current.author,
                        authorEmail: current.email,
                        authoredAt: current.timestamp,
                        summary: current.summary,
                        content: String(line.dropFirst())
                    )
                )
                pending = nil
                continue
            }
            if let header = parseHeader(line) {
                pending = PendingLine(hash: header.hash, original: header.original, final: header.final)
                continue
            }
            guard pending != nil, let separator = line.firstIndex(of: " ") else { continue }
            let key = String(line[..<separator])
            let value = String(line[line.index(after: separator)...])
            switch key {
            case "author": pending?.author = value
            case "author-mail":
                pending?.email = value.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            case "author-time":
                if let seconds = TimeInterval(value) {
                    pending?.timestamp = Date(timeIntervalSince1970: seconds)
                }
            case "summary": pending?.summary = value
            default: break
            }
        }
        return result
    }

    private static func parseHeader(_ line: String) -> GitBlameHeader? {
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard fields.count >= 3 else { return nil }
        let hash = fields[0].hasPrefix("^") ? fields[0].dropFirst() : fields[0][...]
        guard hash.count >= 40,
              hash.allSatisfy(\.isHexDigit),
              let original = Int(fields[1]),
              let final = Int(fields[2]) else { return nil }
        return GitBlameHeader(hash: String(hash), original: original, final: final)
    }

    private func validate(_ path: String) throws {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains(where: \.isNewline),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) else {
            throw GitFileHistoryError.invalidPath
        }
    }
}
