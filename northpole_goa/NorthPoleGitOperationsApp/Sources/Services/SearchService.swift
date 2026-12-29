import Darwin
import Foundation

/// Local search. Folder searches walk the directory tree; global searches use Spotlight (`mdfind`).
///
/// Results are streamed in batches so a UI can show them while the search is still running, and
/// every search stops promptly when the consuming task is cancelled (the walk is aborted and any
/// `mdfind` child process is terminated). Filename matching is the default; optional content search
/// reads only known UTF-8 text formats up to the configured size limit.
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
        let searchContents = query.searchContents

        return AsyncThrowingStream<Event, Error> { continuation in
            let matcher: SearchMatcher
            do {
                matcher = try SearchMatcher(text)
            } catch {
                continuation.finish(throwing: error)
                return
            }
            guard !matcher.isEmpty, limit > 0 else {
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
                        searchContents: searchContents,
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
        return SearchRankingService.rank(all, for: query)
    }

    // MARK: Worker

    private struct SearchContext {
        let scope: SearchScope
        let text: String
        let matcher: SearchMatcher
        let root: URL
        let naturalLanguage: Bool
        let searchContents: Bool
        let showHidden: Bool
        let limit: Int
        let cancellation: SearchProcessCancellation
        let emit: (Event) -> Void
    }

    private struct SearchOptions {
        let searchContents: Bool
        let showHidden: Bool
        let limit: Int
    }

    private static func run(_ context: SearchContext) throws {
        var batcher = SearchBatcher { context.emit(.items($0)) }
        let searchOptions = SearchOptions(
            searchContents: context.searchContents,
            showHidden: context.showHidden,
            limit: context.limit
        )
        let truncated = try runScope(context, options: searchOptions, batcher: &batcher)
        batcher.finish()
        if truncated { context.emit(.truncated) }
    }

    private static func runScope(
        _ context: SearchContext,
        options: SearchOptions,
        batcher: inout SearchBatcher
    ) throws -> Bool {
        switch context.scope {
        case .currentFolder:
            return try listFolder(
                root: context.root,
                matcher: context.matcher,
                searchOptions: options,
                batcher: &batcher
            )
        case .recursive:
            return try walk(
                root: context.root,
                matcher: context.matcher,
                searchOptions: options,
                batcher: &batcher
            )
        case .global:
            let arguments = context.naturalLanguage
                && !context.searchContents
                && !context.matcher.hasOperators
                && !context.text.hasPrefix("-")
                ? ["-interpret", context.text]
                : [spotlightPredicate(for: context.matcher, searchContents: context.searchContents)]
            let outcome = try spotlight(
                arguments: arguments,
                showHidden: context.showHidden,
                limit: context.limit,
                matcher: context.matcher,
                root: context.root,
                searchContents: context.searchContents,
                batcher: &batcher,
                cancellation: context.cancellation
            )
            switch outcome {
            case .completed(let wasTruncated):
                return wasTruncated
            case .unavailable:
                return try walk(
                    root: FileManager.default.homeDirectoryForCurrentUser,
                    matcher: context.matcher,
                    searchOptions: options,
                    batcher: &batcher
                )
            }
        }
    }

    /// Non-recursive: streams direct children of `root`. Truncation means an extra match exists.
    private static func listFolder(
        root: URL,
        matcher: SearchMatcher,
        searchOptions: SearchOptions,
        batcher: inout SearchBatcher
    ) throws -> Bool {
        var rootEnumerationError: Error?
        let enumerator = try FileSystemService.makeEnumerator(at: root, showHidden: searchOptions.showHidden) {
            rootEnumerationError = $0
        }
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            enumerator.skipDescendants()
            guard matches(
                url,
                matcher: matcher,
                searchContents: searchOptions.searchContents,
                root: root
            ), let item = try? FileItem(url: url) else { continue }
            if batcher.total >= searchOptions.limit { return true }
            batcher.add(item)
        }
        if let rootEnumerationError { throw FileSystemService.map(rootEnumerationError, root) }
        return false
    }

    /// Supported text formats are allow-listed; binary and oversized files are never loaded.
    private static let contentSearchMaximumBytes = 2 * 1024 * 1024
    private static let searchableTextExtensions: Set<String> = [
        "txt", "md", "markdown", "rst", "csv", "tsv", "json", "jsonl", "yaml", "yml",
        "toml", "xml", "html", "htm", "css", "js", "jsx", "mjs", "cjs", "ts", "tsx",
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "py", "rb", "go", "rs",
        "java", "kt", "kts", "sh", "zsh", "bash", "sql", "r", "jl", "log", "conf",
        "ini", "cfg", "plist", "gradle", "properties", "ipynb", "gitignore", "gitattributes"
    ]
    private static let searchableTextNames: Set<String> = [
        "readme", "license", "makefile", "dockerfile", "gemfile", "procfile",
        ".gitignore", ".gitattributes", ".editorconfig", ".env"
    ]

    private static func matches(
        _ url: URL,
        matcher: SearchMatcher,
        searchContents: Bool,
        root: URL,
        absolutePathMatching: Bool = false
    ) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let itemPath = url.standardizedFileURL.path
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        let relativePath = !absolutePathMatching && itemPath.hasPrefix(prefix)
            ? String(itemPath.dropFirst(prefix.count))
            : itemPath
        guard matcher.matchesPath(relativePath, fileExtension: url.pathExtension) else { return false }
        if matcher.matches(url.lastPathComponent) { return true }
        return searchContents && !matcher.terms.isEmpty && matchesTextContent(url, matcher: matcher)
    }

    private static func matchesTextContent(_ url: URL, matcher: SearchMatcher) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        guard searchableTextNames.contains(name) || searchableTextExtensions.contains(ext) else {
            return false
        }
        guard let contents = readUTF8Contents(from: url) else { return false }
        return matcher.matches(contents)
    }

    /// Opens a regular file without following symlinks and reads at most the limit plus one byte.
    private static func readUTF8Contents(from url: URL) -> String? {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0,
              metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_size >= 0,
              metadata.st_size <= off_t(contentSearchMaximumBytes) else {
            return nil
        }

        do {
            var data = Data()
            while data.count <= contentSearchMaximumBytes {
                let remaining = contentSearchMaximumBytes + 1 - data.count
                let requestSize = min(64 * 1024, remaining)
                guard let chunk = try handle.read(upToCount: requestSize), !chunk.isEmpty else { break }
                data.append(chunk)
            }
            guard data.count <= contentSearchMaximumBytes, !data.contains(0) else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    /// Folders skipped during recursive search unless the search term names them.
    private static let heavyDirectoryNames: Set<String> = [".git", "node_modules", ".build", "DerivedData"]

    /// Recursive walk. Names are matched from the URL, and a `FileItem` (which reads about ten
    /// resource keys) is only built for actual matches. Returns true if the limit was hit.
    private static func walk(
        root: URL,
        matcher: SearchMatcher,
        searchOptions: SearchOptions,
        batcher: inout SearchBatcher
    ) throws -> Bool {
        var enumerationOptions: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !searchOptions.showHidden { enumerationOptions.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: enumerationOptions,
            errorHandler: { _, _ in true } // unreadable folders are skipped, not fatal
        ) else { return false }

        var visited = 0
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            visited += 1
            if visited % 256 == 0 { batcher.flushIfDue() }

            let name = url.lastPathComponent
            if matches(
                url,
                matcher: matcher,
                searchContents: searchOptions.searchContents,
                root: root
            ), let item = try? FileItem(url: url) {
                if batcher.total >= searchOptions.limit { return true }
                batcher.add(item)
            }
            // Dependency and build folders are huge and rarely searched by accident. Descend into them
            // only when the search names the folder itself.
            if Self.heavyDirectoryNames.contains(name),
               !matcher.hasPathFilters,
               !matcher.matches(name) {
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
    private static func spotlightPredicate(
        for matcher: SearchMatcher,
        searchContents: Bool
    ) -> String {
        let filenameQuery = spotlightTermPredicates(matcher.terms, attribute: "kMDItemFSName")
        guard searchContents, !matcher.terms.isEmpty else { return filenameQuery }
        let contentQuery = spotlightTermPredicates(matcher.terms, attribute: "kMDItemTextContent")
        return "(\(filenameQuery)) || (\(contentQuery))"
    }

    private static func spotlightTermPredicates(_ terms: [String], attribute: String) -> String {
        guard !terms.isEmpty else { return "\(attribute) == \"*\"" }
        return terms.map { term in
            let escaped = term
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\(attribute) == \"*\(escaped)*\"cd"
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
    private struct SpotlightReadResult {
        let produced: Int
        let truncated: Bool
    }

    // swiftlint:disable:next function_parameter_count
    private static func spotlight(
        arguments: [String],
        showHidden: Bool,
        limit: Int,
        matcher: SearchMatcher,
        root: URL,
        searchContents: Bool,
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

        let result = try readSpotlightOutput(
            process: process,
            reader: output.fileHandleForReading,
            showHidden: showHidden,
            limit: limit,
            matcher: matcher,
            root: root,
            searchContents: searchContents,
            batcher: &batcher
        )
        process.waitUntilExit()
        try Task.checkCancellation()
        if !result.truncated, result.produced == 0, process.terminationStatus != 0 {
            return .unavailable
        }
        return .completed(truncated: result.truncated)
    }

    // swiftlint:disable:next function_parameter_count
    private static func readSpotlightOutput(
        process: Process,
        reader: FileHandle,
        showHidden: Bool,
        limit: Int,
        matcher: SearchMatcher,
        root: URL,
        searchContents: Bool,
        batcher: inout SearchBatcher
    ) throws -> SpotlightReadResult {
        var buffer = Data()
        var produced = 0
        var truncated = false

        reading: while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)

            for path in Self.extractCompleteSpotlightLines(from: &buffer) {
                let url = URL(fileURLWithPath: path)
                guard isWanted(path: path, showHidden: showHidden),
                      matches(
                        url,
                        matcher: matcher,
                        searchContents: searchContents,
                        root: root
                      ),
                      let item = try? FileItem(url: url) else { continue }
                if produced >= limit {
                    truncated = true
                    process.terminate()
                    break reading
                }
                batcher.add(item)
                produced += 1
            }

            try Task.checkCancellation()
            batcher.flushIfDue()
        }
        return SpotlightReadResult(produced: produced, truncated: truncated)
    }

    // MARK: Compatibility helpers (kept because they are internal API)
    /// Removes complete newline-delimited records from a streaming Spotlight buffer.
    /// Invalid UTF-8 records are skipped but always consumed, so malformed filenames cannot stall the reader.
    static func extractCompleteSpotlightLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        var lineStart = buffer.startIndex
        while lineStart < buffer.endIndex,
              let newline = buffer[lineStart...].firstIndex(of: 0x0A) {
            let lineData = buffer[lineStart..<newline]
            lineStart = buffer.index(after: newline)
            if let line = String(data: lineData, encoding: .utf8) {
                lines.append(line)
            }
        }
        if lineStart > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex..<lineStart)
        }
        return lines
    }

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
        var remaining = data
        var lines = extractCompleteSpotlightLines(from: &remaining)
        if !remaining.isEmpty, let finalLine = String(data: remaining, encoding: .utf8) {
            lines.append(finalLine)
        }
        return lines.compactMap { line in
            let path = line.trimmingCharacters(in: .whitespacesAndNewlines)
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

/// Applies the plain-text and optional developer search operators consistently in every scope.
struct SearchMatcher: Sendable {
    private let query: DeveloperSearchQuery

    var terms: [String] { query.textTerms }
    var hasOperators: Bool { query.hasOperators }
    var hasPathFilters: Bool { query.hasPathFilters }
    var isEmpty: Bool { query.isEmpty }

    init(_ text: String) throws {
        query = try DeveloperSearchQuery.parse(text)
    }

    func matches(_ value: String) -> Bool {
        query.matchesText(value)
    }

    func matchesPath(_ relativePath: String, fileExtension: String) -> Bool {
        query.matchesPath(relativePath, fileExtension: fileExtension)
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
