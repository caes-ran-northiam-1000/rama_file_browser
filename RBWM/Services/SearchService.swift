import Foundation

/// Local search using a bounded directory walk or macOS Spotlight for global queries.
struct SearchService: Sendable {
    func search(_ query: SearchQuery, showHidden: Bool = false) async throws -> [FileItem] {
        let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let root = query.root ?? FileManager.default.homeDirectoryForCurrentUser

        switch query.scope {
        case .currentFolder:
            let items = try await FileSystemService().list(root, showHidden: showHidden)
            return items.filter { matches($0, text: text) }
        case .recursive:
            let worker = Task.detached(priority: .userInitiated) {
                try Self.walk(root: root, matching: text, showHidden: showHidden)
            }
            return try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
        case .global:
            let processCancellation = SearchProcessCancellation()
            let worker = Task.detached(priority: .userInitiated) {
                let spotlightResult = Self.spotlightURLs(
                    matching: text,
                    naturalLanguage: query.naturalLanguage,
                    cancellation: processCancellation
                )
                try Task.checkCancellation()
                return try Self.resolveGlobalResults(from: spotlightResult, showHidden: showHidden) {
                    try Self.walk(
                        root: FileManager.default.homeDirectoryForCurrentUser,
                        matching: text,
                        showHidden: showHidden
                    )
                }
            }
            return try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
                processCancellation.cancel()
            }
        }
    }

    func search(
        tag: String,
        under root: URL = FileManager.default.homeDirectoryForCurrentUser,
        showHidden: Bool = false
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

    private func matches(_ item: FileItem, text: String) -> Bool {
        item.name.localizedCaseInsensitiveContains(text) || item.kind.localizedCaseInsensitiveContains(text)
    }

    private static func walk(root: URL, matching text: String, showHidden: Bool) throws -> [FileItem] {
        let options: FileManager.DirectoryEnumerationOptions = showHidden
            ? [.skipsPackageDescendants]
            : [.skipsPackageDescendants, .skipsHiddenFiles]
        let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: FileSystemService.keys,
            options: options
        )
        var results: [FileItem] = []
        while let url = enumerator?.nextObject() as? URL {
            try Task.checkCancellation()
            guard let item = try? FileItem(url: url) else { continue }
            if item.name.localizedCaseInsensitiveContains(text) || item.kind.localizedCaseInsensitiveContains(text) {
                results.append(item)
            }
        }
        return results
    }

    private static func spotlightURLs(
        matching text: String,
        naturalLanguage: Bool,
        cancellation: SearchProcessCancellation
    ) -> SpotlightSearchResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = naturalLanguage ? ["-interpret", text] : ["-name", text]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            cancellation.attach(process)
            defer { cancellation.detach(process) }
            let data = Self.readBounded(output.fileHandleForReading, maximumBytes: 16 * 1_024 * 1_024)
            process.waitUntilExit()
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else { return .unavailable }
            return .completed(Self.parseSpotlightOutput(data))
        } catch {
            if process.isRunning { process.terminate() }
            return .unavailable
        }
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
        guard let output = String(data: data, encoding: .utf8) else { return [] }
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            let path = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path)
        }
    }

    /// Continues draining the pipe after reaching the cap so the child cannot block on a full pipe.
    private static func readBounded(_ handle: FileHandle, maximumBytes: Int) -> Data {
        var retained = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { return retained }
            let remaining = maximumBytes - retained.count
            if remaining > 0 {
                retained.append(chunk.prefix(remaining))
            }
        }
    }
}


/// Distinguishes a successful empty Spotlight query from Spotlight being unavailable.
/// An empty result is final; recursively crawling the home folder in that case is wasteful.
enum SpotlightSearchResult: Sendable {
    case completed([URL])
    case unavailable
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
