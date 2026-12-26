import Foundation

struct QuickOpenEntry: Hashable, Identifiable, Sendable {
    let path: String
    let isDirectory: Bool

    var id: String { path }
}

struct QuickOpenIndex: Sendable {
    let root: URL
    let entries: [QuickOpenEntry]
}

struct QuickOpenService: Sendable {
    func index(startingAt directory: URL, overridePath: String? = nil) async throws -> QuickOpenIndex {
        let controller = QuickOpenProcessController()
        let worker = Task.detached(priority: .userInitiated) {
            guard let gitURL = GitService.locateGit(overridePath: overridePath) else {
                throw GitServiceError.gitNotFound
            }
            let rootOutput = try controller.run(
                gitURL,
                arguments: ["rev-parse", "--show-toplevel"],
                directory: directory
            )
            guard let rootPath = String(data: rootOutput, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !rootPath.isEmpty else {
                throw GitServiceError.commandFailed("Git did not return a repository root.")
            }
            let root = URL(fileURLWithPath: rootPath, isDirectory: true).standardizedFileURL
            let filesOutput = try controller.run(
                gitURL,
                arguments: ["ls-files", "--cached", "--others", "--exclude-standard", "--directory", "-z"],
                directory: root
            )
            try Task.checkCancellation()
            let paths = Self.parsePaths(filesOutput)
            return QuickOpenIndex(root: root, entries: Self.entries(in: paths))
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            controller.cancel()
            worker.cancel()
        }
    }

    static func parsePaths(_ data: Data) -> [(path: String, isDirectory: Bool)] {
        data.split(separator: 0, omittingEmptySubsequences: true).compactMap { component in
            guard let path = String(data: component, encoding: .utf8), !path.isEmpty else { return nil }
            let isDirectory = path.hasSuffix("/")
            let cleanPath = isDirectory ? String(path.dropLast()) : path
            guard !cleanPath.isEmpty, !cleanPath.hasPrefix("/") else { return nil }
            let components = cleanPath.split(separator: "/", omittingEmptySubsequences: false)
            guard !components.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
            return (cleanPath, isDirectory)
        }
    }

    static func entries(in paths: [(path: String, isDirectory: Bool)]) -> [QuickOpenEntry] {
        var entries: [String: Bool] = [:]
        for item in paths {
            entries[item.path] = item.isDirectory
            var parent = (item.path as NSString).deletingLastPathComponent
            while !parent.isEmpty && parent != "." {
                entries[parent] = true
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return entries
            .map { QuickOpenEntry(path: $0.key, isDirectory: $0.value) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}

enum QuickOpenMatcher {
    static func rank(
        _ entries: [QuickOpenEntry],
        query: String,
        limit: Int = 50
    ) throws -> [QuickOpenEntry] {
        let needle = normalize(query)
        guard !needle.isEmpty else { return Array(entries.prefix(limit)) }
        var matches: [(entry: QuickOpenEntry, score: Int)] = []
        matches.reserveCapacity(min(entries.count, limit * 4))

        for (index, entry) in entries.enumerated() {
            if index.isMultiple(of: 512) { try Task.checkCancellation() }
            if let score = score(entry.path, for: needle) {
                matches.append((entry, score))
            }
        }
        return matches
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.entry.path.localizedStandardCompare($1.entry.path) == .orderedAscending
            }
            .prefix(limit)
            .map(\.entry)
    }

    private static func score(_ path: String, for needle: String) -> Int? {
        let candidate = Array(normalize(path))
        let query = Array(needle)
        guard !query.isEmpty else { return 0 }

        var queryIndex = 0
        var previousMatch = -2
        var total = 0
        let basenameStart = (candidate.lastIndex(of: "/").map { $0 + 1 }) ?? 0

        for (index, character) in candidate.enumerated() {
            guard queryIndex < query.count else { break }
            guard character == query[queryIndex] else { continue }
            let isBoundary = index == 0 || "/_- .".contains(candidate[index - 1])
            let isConsecutive = index == previousMatch + 1
            total += 10
            if isBoundary { total += 18 }
            if isConsecutive { total += 12 }
            if index >= basenameStart { total += 8 }
            total -= max(0, index - previousMatch - 1)
            previousMatch = index
            queryIndex += 1
            if queryIndex == query.count {
                total -= basenameStart / 4
                return total
            }
        }
        return nil
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}

private final class QuickOpenProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var activeProcess: Process?
    private var isCancelled = false

    func run(_ executable: URL, arguments: [String], directory: URL) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        lock.lock()
        guard !isCancelled else {
            lock.unlock()
            throw CancellationError()
        }
        activeProcess = process
        do {
            try process.run()
            lock.unlock()
        } catch {
            activeProcess = nil
            lock.unlock()
            throw error
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        lock.lock()
        activeProcess = nil
        let cancelled = isCancelled
        lock.unlock()
        if cancelled { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Git could not index this repository."
            throw GitServiceError.commandFailed(message)
        }
        return data
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let process = activeProcess
        lock.unlock()
        if process?.isRunning == true { process?.terminate() }
    }
}
