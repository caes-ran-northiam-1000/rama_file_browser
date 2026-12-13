import Foundation

/// Local search. Folder searches walk the directory tree; global searches use Spotlight (`mdfind`).
///
/// Results are streamed in batches so a UI can show them while the search is still running, and
/// every search stops promptly when the consuming task is cancelled (the walk is aborted and any
/// `mdfind` child process is terminated). Matching is on the file name only: every whitespace
/// separated term must appear in the name, ignoring case and diacritics.
struct SearchService: Sendable {
    enum Event: Sendable {
        /// A batch of new matches.
        case items([FileItem])
        /// The result limit was reached, so more matches exist than were delivered.
        case truncated
    }

    /// Limit for callers that collect everything (the browser's inline search).
    static let defaultLimit = 20_000
    /// Limit for the search window, which keeps the table responsive.
    static let panelLimit = 5_000

    // MARK: Streaming search

    func stream(
        _ query: SearchQuery,
        showHidden: Bool = false,
        limit: Int = SearchService.defaultLimit
    ) -> AsyncThrowingStream<Event, Error> {
        // Copy plain values out of the query so the detached worker captures only Sendable data.
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = query.root ?? FileManager.default.homeDirectoryForCurrentUser
        let scope = query.scope
        let naturalLanguage = query.naturalLanguage

        return AsyncThrowingStream<Event, Error> { continuation in
            guard let matcher = SearchMatcher(text) else {
                continuation.finish()
                return
            }
            let cancellation = SearchProcessCancellation()
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    let context = SearchContext(
                        scope: scope,
                        text: text,
                        matcher: matcher,
                        root: root,
                        naturalLanguage: naturalLanguage,
                        showHidden: showHidden,
                        limit: limit,
                        cancellation: cancellation,
                        emit: { event in _ = continuation.yield(event) }
                    )
                    try Self.run(context)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                worker.cancel()
                cancellation.cancel()
            }
        }
    }

    /// Collects a whole search. Used by the browser's inline search.
    func search(_ query: SearchQuery, showHidden: Bool = false) async throws -> [FileItem] {
        var all: [FileItem] = []
        for try await event in stream(query, showHidden: showHidden) {
            if case .items(let batch) = event { all.append(contentsOf: batch) }
        }
        try Task.checkCancellation()
        return all
    }

    func search(
        tag: String,
        under root: URL = FileManager.default.homeDirectoryForCurrentUser,
        showHidden: Bool = false,
        limit: Int = SearchService.defaultLimit
    ) async throws -> [FileItem] {
        let worker = Task.detached(priority: .utility) {
            let options: FileManager.DirectoryEnumerationOptions = showHidden
                ? [.skipsPackageDescendants]
                : [.skipsPackageDescendants, .skipsHiddenFiles]
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: FileSystemService.keys,
                options: options
            )
            var matches: [FileItem] = []
            while let url = enumerator?.nextObject() as? URL {
                try Task.checkCancellation()
                guard let item = try? FileItem(url: url) else { continue }
                if item.tagNames.contains(where: { $0.localizedCaseInsensitiveContains(tag) }) {
                    matches.append(item)
                    // Same bound the streaming search applies, so a tag over a large home folder stays responsive.
                    if matches.count >= limit { break }
                }
            }
            return matches
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    // MARK: Worker

    private struct SearchContext {
        let scope: SearchScope
        let text: String
        let matcher: SearchMatcher
        let root: URL
        let naturalLanguage: Bool
        let showHidden: Bool
        let limit: Int
        let cancellation: SearchProcessCancellation
        let emit: (Event) -> Void
    }

    private static func run(_ context: SearchContext) throws {
        var batcher = SearchBatcher { context.emit(.items($0)) }
        var truncated = false

        switch context.scope {
        case .currentFolder:
            truncated = try listFolder(
                root: context.root,
                matcher: context.matcher,
                showHidden: context.showHidden,
                limit: context.limit,
                batcher: &batcher
            )
        case .recursive:
            truncated = try walk(
                root: context.root,
                matcher: context.matcher,
                showHidden: context.showHidden,
                limit: context.limit,
                batcher: &batcher
            )
        case .global:
            // Natural-language queries are handed to Spotlight as-is, unless they could be read as an option.
            let arguments = context.naturalLanguage && !context.text.hasPrefix("-")
                ? ["-interpret", context.text]
                : [spotlightPredicate(for: context.matcher)]
            let outcome = try spotlight(
                arguments: arguments,
                showHidden: context.showHidden,
                limit: context.limit,
                batcher: &batcher,
                cancellation: context.cancellation
            )
            switch outcome {
            case .completed(let wasTruncated):
                truncated = wasTruncated
            case .unavailable:
                // Spotlight could not run at all: fall back to walking the home folder.
                truncated = try walk(
                    root: FileManager.default.homeDirectoryForCurrentUser,
                    matcher: context.matcher,
                    showHidden: context.showHidden,
                    limit: context.limit,
                    batcher: &batcher
                )
            }
        }

        batcher.finish()
        if truncated { context.emit(.truncated) }
    }

    /// Non-recursive: direct children of `root`. Returns true if the limit was hit.
    private static func listFolder(
        root: URL, matcher: SearchMatcher, showHidden: Bool, limit: Int, batcher: inout SearchBatcher
    ) throws -> Bool {
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: options
        )
        for url in urls {
            try Task.checkCancellation()
            guard matcher.matches(url.lastPathComponent), let item = try? FileItem(url: url) else { continue }
            batcher.add(item)
            if batcher.total >= limit { return true }
        }
        return false
    }

    /// Folders skipped during recursive search unless the search term names them.
    private static let heavyDirectoryNames: Set<String> = [".git", "node_modules", ".build", "DerivedData"]

    /// Recursive walk. Names are matched from the URL, and a `FileItem` (which reads about ten
    /// resource keys) is only built for actual matches. Returns true if the limit was hit.
    private static func walk(
        root: URL, matcher: SearchMatcher, showHidden: Bool, limit: Int, batcher: inout SearchBatcher
    ) throws -> Bool {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: options,
            errorHandler: { _, _ in true } // unreadable folders are skipped, not fatal
        ) else { return false }

        var visited = 0
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            visited += 1
            if visited % 256 == 0 { batcher.flushIfDue() }

            let name = url.lastPathComponent
            if matcher.matches(name), let item = try? FileItem(url: url) {
                batcher.add(item)
                if batcher.total >= limit { return true }
            }
            // Dependency and build folders are huge and rarely searched by accident. Descend into them
            // only when the search names the folder itself.
            if Self.heavyDirectoryNames.contains(name), !matcher.matches(name) {
                enumerator.skipDescendants()
            }
        }
        return false
    }

    // MARK: Spotlight

    private enum SpotlightOutcome {
        case completed(truncated: Bool)
        case unavailable
    }

    /// `kMDItemFSName == "*term*"cd && ...` where `c` = case-insensitive, `d` = diacritic-insensitive.
    private static func spotlightPredicate(for matcher: SearchMatcher) -> String {
        matcher.terms
            .map { term in
                let escaped = term
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                return "kMDItemFSName == \"*\(escaped)*\"cd"
            }
            .joined(separator: " && ")
    }

    private static let packageMarkers = [
        ".app/", ".framework/", ".bundle/", ".plugin/", ".appex/", ".kext/",
        ".xcodeproj/", ".xcworkspace/", ".photoslibrary/"
    ]

    /// Spotlight indexes the inside of app bundles and hidden folders; the folder walk skips both.
    private static func isWanted(path: String, showHidden: Bool) -> Bool {
        guard path.hasPrefix("/") else { return false }
        if !showHidden, path.contains("/.") { return false }
        for marker in packageMarkers where path.contains(marker) { return false }
        return true
    }

    /// Runs `mdfind` and turns its output into items as it arrives. The child is terminated as
    /// soon as the limit is reached or the task is cancelled.
    private static func spotlight(
        arguments: [String],
        showHidden: Bool,
        limit: Int,
        batcher: inout SearchBatcher,
        cancellation: SearchProcessCancellation
    ) throws -> SpotlightOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .unavailable }

        cancellation.attach(process)
        defer {
            cancellation.detach(process)
            if process.isRunning { process.terminate() }
        }

        let reader = output.fileHandleForReading
        var buffer = Data()
        var produced = 0
        var truncated = false

        reading: while true {
            let chunk = reader.availableData // blocks; returns empty at EOF or when the child is terminated
            if chunk.isEmpty { break }
            buffer.append(chunk)

            var lineStart = buffer.startIndex
            while let newline = buffer[lineStart...].firstIndex(of: 0x0A) {
                let lineData = buffer[lineStart..<newline]
                guard let path = String(bytes: lineData, encoding: .utf8) else { continue }
                lineStart = buffer.index(after: newline)
                guard isWanted(path: path, showHidden: showHidden),
                      let item = try? FileItem(url: URL(fileURLWithPath: path)) else { continue }
                batcher.add(item)
                produced += 1
                if produced >= limit {
                    truncated = true
                    process.terminate()
                    break reading
                }
            }
            buffer.removeSubrange(buffer.startIndex..<lineStart)

            try Task.checkCancellation()
            batcher.flushIfDue()
        }

        process.waitUntilExit()
        try Task.checkCancellation()
        if !truncated, produced == 0, process.terminationStatus != 0 { return .unavailable }
        return .completed(truncated: truncated)
    }

    // MARK: Compatibility helpers (kept because they are internal API)

    static func resolveGlobalResults(
        from spotlight: SpotlightSearchResult,
        showHidden: Bool,
        fallback: () throws -> [FileItem]
    ) rethrows -> [FileItem] {
        switch spotlight {
        case .completed(let urls):
            return urls.compactMap { try? FileItem(url: $0) }
                .filter { showHidden || !$0.isHidden }
        case .unavailable:
            return try fallback()
        }
    }

    /// Converts newline-delimited `mdfind` output into file URLs.
    /// Invalid UTF-8, blank lines and non-absolute paths are ignored safely.
    static func parseSpotlightOutput(_ data: Data) -> [URL] {
        guard let output = String(bytes: data, encoding: .utf8) else { return [] }
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let path = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path)
        }
    }
}

/// Distinguishes a successful empty Spotlight query from Spotlight being unavailable.
enum SpotlightSearchResult: Sendable {
    case completed([URL])
    case unavailable
}

/// Splits a query into terms. A name matches when it contains every term.
struct SearchMatcher: Sendable {
    let terms: [String]

    init?(_ text: String) {
        let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return nil }
        self.terms = terms
    }

    func matches(_ name: String) -> Bool {
        terms.allSatisfy { name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// Hands results to the consumer in small batches (by count or by time) instead of one at a time.
private struct SearchBatcher {
    private var pending: [FileItem] = []
    private var lastFlush = Date()
    private(set) var total = 0
    private let flush: ([FileItem]) -> Void

    init(flush: @escaping ([FileItem]) -> Void) {
        self.flush = flush
    }

    mutating func add(_ item: FileItem) {
        pending.append(item)
        total += 1
        if pending.count >= 200 { finish() } else { flushIfDue() }
    }

    mutating func flushIfDue() {
        guard !pending.isEmpty, Date().timeIntervalSince(lastFlush) >= 0.15 else { return }
        finish()
    }

    mutating func finish() {
        guard !pending.isEmpty else { return }
        flush(pending)
        pending.removeAll(keepingCapacity: true)
        lastFlush = Date()
    }
}

/// Allows the caller's task cancellation to terminate a running Spotlight process.
private final class SearchProcessCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isCancelled = false

    func attach(_ process: Process) {
        lock.lock()
        self.process = process
        let shouldTerminate = isCancelled
        lock.unlock()
        if shouldTerminate, process.isRunning { process.terminate() }
    }

    func detach(_ process: Process) {
        lock.lock()
        if self.process === process { self.process = nil }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let activeProcess = process
        lock.unlock()
        if activeProcess?.isRunning == true { activeProcess?.terminate() }
    }
}
