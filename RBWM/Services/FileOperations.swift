import Darwin
import Foundation

enum FileOperationError: Error, Equatable, LocalizedError, Sendable {
    case nameInUse(String)
    case failed(String)
    case invalidTransfer
    case copiedButOriginalKept(String)
    case undoDestinationOccupied(String)

    var errorDescription: String? {
        switch self {
        case .nameInUse(let name): return "An item named \(name) already exists in this folder."
        case .failed(let message): return message
        case .invalidTransfer: return "A folder cannot be moved into itself or one of its own subfolders."
        case .copiedButOriginalKept(let name):
            return "\(name) was copied, but macOS could not move the original to the Bin. Both copies were kept."
        case .undoDestinationOccupied(let name):
            return "Undo could not restore \(name) because another item now occupies its original location. The Bin copy was kept."
        }
    }
}

/// File operations, including reversible operations for the native UndoManager.
struct FileOperations: Sendable {
    func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(trimmedName) else { throw FileOperationError.failed("Enter a valid item name.") }
        let destination = url.deletingLastPathComponent().appendingPathComponent(trimmedName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw FileOperationError.nameInUse(trimmedName)
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
    }

    /// Executes a multi-item rename with staging and rollback. All sources and destinations
    /// must be in the same folder; staging permits swaps and prevents partial name collisions.
    @discardableResult
    func renameItems(_ moves: [FileRenameMove]) throws -> [URL] {
        guard !moves.isEmpty else { return [] }
        let parent = try validateRenameMoves(moves)
        let temporaryURLs = moves.map { _ in
            parent.appendingPathComponent(".rbwm-rename-\(UUID().uuidString).tmp")
        }
        try stageRenameSources(moves, at: temporaryURLs)
        try finalizeRenameTargets(moves, from: temporaryURLs)
        return moves.map(\.destination)
    }

    private func validateRenameMoves(_ moves: [FileRenameMove]) throws -> URL {
        let parent = moves[0].source.deletingLastPathComponent().standardizedFileURL
        let sourcePaths = moves.map { $0.source.standardizedFileURL.path }
        let destinationPaths = moves.map { $0.destination.standardizedFileURL.path }
        guard Set(sourcePaths).count == moves.count,
              Set(destinationPaths).count == moves.count,
              moves.allSatisfy({
                  $0.source.deletingLastPathComponent().standardizedFileURL == parent
                      && $0.destination.deletingLastPathComponent().standardizedFileURL == parent
                      && Self.isValidName($0.destination.lastPathComponent)
              }) else {
            throw FileOperationError.failed("Batch rename requires unique names in one folder.")
        }

        let sourceSet = Set(sourcePaths)
        for move in moves {
            guard FileManager.default.fileExists(atPath: move.source.path) else {
                throw FileOperationError.failed("\(move.source.lastPathComponent) no longer exists.")
            }
            let destinationExists = FileManager.default.fileExists(atPath: move.destination.path)
            let destinationIsSource = sourceSet.contains(move.destination.standardizedFileURL.path)
            if destinationExists && !destinationIsSource {
                throw FileOperationError.nameInUse(move.destination.lastPathComponent)
            }
        }
        return parent
    }

    private func stageRenameSources(
        _ moves: [FileRenameMove],
        at temporaryURLs: [URL]
    ) throws {
        var stagedIndices: [Int] = []
        do {
            for index in moves.indices {
                try FileManager.default.moveItem(at: moves[index].source, to: temporaryURLs[index])
                stagedIndices.append(index)
            }
        } catch {
            let failures = restoreStagedSources(moves, at: temporaryURLs, indices: Array(stagedIndices.reversed()))
            let suffix = failures.isEmpty ? "" : " Rollback was incomplete: " + failures.joined(separator: "; ")
            throw FileOperationError.failed(
                "Batch rename could not stage all items: \(error.localizedDescription).\(suffix)"
            )
        }
    }

    private func finalizeRenameTargets(
        _ moves: [FileRenameMove],
        from temporaryURLs: [URL]
    ) throws {
        var completedCount = 0
        do {
            for index in moves.indices {
                try FileManager.default.moveItem(at: temporaryURLs[index], to: moves[index].destination)
                completedCount += 1
            }
        } catch {
            let failures = restoreFinalizedSources(moves, from: temporaryURLs, completedCount: completedCount)
            let suffix = failures.isEmpty ? "" : " Rollback was incomplete: " + failures.joined(separator: "; ")
            throw FileOperationError.failed("Batch rename failed: \(error.localizedDescription).\(suffix)")
        }
    }

    private func restoreStagedSources(
        _ moves: [FileRenameMove],
        at temporaryURLs: [URL],
        indices: [Int]
    ) -> [String] {
        var failures: [String] = []
        for index in indices {
            do {
                try FileManager.default.moveItem(at: temporaryURLs[index], to: moves[index].source)
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        return failures
    }

    // Internal so the partial-cycle rollback path can be exercised deterministically in tests.
    func restoreFinalizedSources(
        _ moves: [FileRenameMove],
        from temporaryURLs: [URL],
        completedCount: Int
    ) -> [String] {
        guard !moves.isEmpty else { return [] }

        let parent = moves[0].source.deletingLastPathComponent()
        var failures: [String] = []
        var rollbackStages: [(index: Int, url: URL)] = []

        // Move every available item out of the destination/source namespace first.
        // This is essential for swaps and longer rename cycles: a direct restore may
        // otherwise encounter another not-yet-restored item occupying its source name.
        for index in moves.indices.reversed() {
            let currentURL = index < completedCount ? moves[index].destination : temporaryURLs[index]
            guard FileManager.default.fileExists(atPath: currentURL.path) else {
                failures.append("Could not find an item to restore from \(currentURL.lastPathComponent).")
                continue
            }

            let rollbackURL = parent.appendingPathComponent(".rbwm-rollback-\(UUID().uuidString).tmp")
            do {
                try FileManager.default.moveItem(at: currentURL, to: rollbackURL)
                rollbackStages.append((index, rollbackURL))
            } catch {
                failures.append("Could not stage \(currentURL.lastPathComponent) for rollback: \(error.localizedDescription)")
            }
        }

        // Original source paths are now free for every successfully staged item.
        for stage in rollbackStages.reversed() {
            do {
                try FileManager.default.moveItem(at: stage.url, to: moves[stage.index].source)
            } catch {
                failures.append("Could not restore \(moves[stage.index].source.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return failures
    }

    func batchRename(_ urls: [URL], options: BatchRenameOptions) throws -> [URL] {
        let entries = BatchRenameEngine.preview(urls, options: options)
        guard let invalid = entries.first(where: { !$0.isValid }) else {
            let moves = entries.map {
                FileRenameMove(source: $0.sourceURL, destination: $0.sourceURL.deletingLastPathComponent().appendingPathComponent($0.targetName))
            }
            return try renameItems(moves)
        }
        throw FileOperationError.failed(invalid.issue ?? "Review the batch rename preview.")
    }

    func createFolder(named name: String, in parent: URL) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(trimmed) else { throw FileOperationError.failed("Enter a valid folder name.") }
        let destination = parent.appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw FileOperationError.nameInUse(trimmed)
        }
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            return destination
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
    }

    func createFile(named name: String, in parent: URL) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidName(trimmed) else { throw FileOperationError.failed("Enter a valid file name.") }
        let destination = parent.appendingPathComponent(trimmed)
        let descriptor = destination.path.withCString { path in
            Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o666))
        }
        guard descriptor >= 0 else {
            if errno == EEXIST { throw FileOperationError.nameInUse(trimmed) }
            throw FileOperationError.failed(String(cString: strerror(errno)))
        }
        guard Darwin.close(descriptor) == 0 else {
            let message = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: destination)
            throw FileOperationError.failed(message)
        }
        return destination
    }

    func duplicate(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let baseName = url.deletingPathExtension().lastPathComponent
        let extensionName = url.pathExtension
        let proposed = extensionName.isEmpty ? "\(baseName) copy" : "\(baseName) copy.\(extensionName)"
        let name = uniqueName(proposed, existing: existing)
        let destination = parent.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch { throw FileOperationError.failed(error.localizedDescription) }
    }

    func compress(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let baseName = isDirectory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let archiveName = uniqueName("\(baseName).zip", existing: existing)
        let destination = parent.appendingPathComponent(archiveName)
        let staging = parent.appendingPathComponent(".rbwm-archive-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: staging) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc"]
            + (isDirectory ? ["--keepParent"] : [])
            + [url.path, staging.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        let details = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: details, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw FileOperationError.failed(
                message.flatMap { $0.isEmpty ? nil : $0 } ?? "The archive could not be created."
            )
        }

        do {
            // Finalization fails rather than replacing a destination created during compression.
            try FileManager.default.moveItem(at: staging, to: destination)
        } catch {
            throw FileOperationError.failed(
                "The archive was created, but could not be safely placed: \(error.localizedDescription)"
            )
        }
        return destination
    }

    func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        return resulting as URL?
    }

    /// Restore a Bin item without overwriting an item created at the original path later.
    func restoreFromBin(_ binURL: URL, to originalURL: URL) throws {
        guard !FileManager.default.fileExists(atPath: originalURL.path) else {
            throw FileOperationError.undoDestinationOccupied(originalURL.lastPathComponent)
        }
        guard FileManager.default.fileExists(atPath: binURL.path) else {
            throw FileOperationError.failed("The item is no longer available in the Bin.")
        }
        do {
            try FileManager.default.moveItem(at: binURL, to: originalURL)
        } catch {
            throw FileOperationError.failed("The item could not be restored from the Bin: \(error.localizedDescription)")
        }
    }

    func transfer(_ url: URL, into folder: URL, copy: Bool) throws -> URL {
        try Self.validateTransfer(url, into: folder)
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let name = uniqueName(url.lastPathComponent, existing: existing)
        let destination = folder.appendingPathComponent(name)
        let sameVolume = try Self.isSameVolume(url, folder)
        do {
            if copy || !sameVolume {
                try FileManager.default.copyItem(at: url, to: destination)
            } else {
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            }
        } catch {
            throw FileOperationError.failed(url.lastPathComponent)
        }
        if copy { return destination }
        do {
            _ = try trash(url)
        } catch {
            throw FileOperationError.copiedButOriginalKept(url.lastPathComponent)
        }
        return destination
    }

    private static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255
            && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains(where: { $0.value == 0 })
    }

    private static func validateTransfer(_ sourceURL: URL, into destinationFolder: URL) throws {
        var destinationIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destinationFolder.path, isDirectory: &destinationIsDirectory),
              destinationIsDirectory.boolValue else { throw FileOperationError.invalidTransfer }
        let sourcePath = sourceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let destinationPath = destinationFolder.resolvingSymlinksInPath().standardizedFileURL.path
        guard sourcePath != destinationPath else { throw FileOperationError.invalidTransfer }
        var sourceIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &sourceIsDirectory),
              sourceIsDirectory.boolValue else { return }
        let descendantPrefix = sourcePath == "/" ? "/" : sourcePath + "/"
        guard !destinationPath.hasPrefix(descendantPrefix) else { throw FileOperationError.invalidTransfer }
    }

    private static func isSameVolume(_ sourceURL: URL, _ destinationURL: URL) throws -> Bool {
        let sourceVolume = try sourceURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let destinationVolume = try destinationURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        guard let sourceVolume, let destinationVolume else { return false }
        return sourceVolume.isEqual(destinationVolume)
    }
}

struct UndoableOperation: Sendable {
    let label: String
    let undo: @Sendable () async throws -> Void
}

extension FileOperations {
    func createFolderUndoable(named name: String, in parent: URL) throws -> (URL, UndoableOperation) {
        let folder = try createFolder(named: name, in: parent)
        let operation = UndoableOperation(label: "New Folder") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: folder, resultingItemURL: &resultingURL)
        }
        return (folder, operation)
    }

    func createFileUndoable(named name: String, in parent: URL) throws -> (URL, UndoableOperation) {
        let file = try createFile(named: name, in: parent)
        let operation = UndoableOperation(label: "New File") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: file, resultingItemURL: &resultingURL)
        }
        return (file, operation)
    }

    func createTextFileUndoable(in parent: URL) throws -> (URL, UndoableOperation) {
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let name = uniqueName("Untitled.txt", existing: existing)
        return try createFileUndoable(named: name, in: parent)
    }

    func duplicateUndoable(_ url: URL) throws -> (URL, UndoableOperation) {
        let duplicateURL = try duplicate(url)
        let operation = UndoableOperation(label: "Duplicate") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: duplicateURL, resultingItemURL: &resultingURL)
        }
        return (duplicateURL, operation)
    }

    func compressUndoable(_ url: URL) throws -> (URL, UndoableOperation) {
        let archiveURL = try compress(url)
        let operation = UndoableOperation(label: "Compress") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: archiveURL, resultingItemURL: &resultingURL)
        }
        return (archiveURL, operation)
    }

    func transferUndoable(_ url: URL, into folder: URL, copy: Bool) throws -> (URL, UndoableOperation) {
        try Self.validateTransfer(url, into: folder)
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let name = uniqueName(url.lastPathComponent, existing: existing)
        let destination = folder.appendingPathComponent(name)
        let sameVolume = try Self.isSameVolume(url, folder)

        if copy || !sameVolume {
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                throw FileOperationError.failed(error.localizedDescription)
            }
            if copy {
                let operation = UndoableOperation(label: "Copy") {
                    var resultingURL: NSURL?
                    try FileManager.default.trashItem(at: destination, resultingItemURL: &resultingURL)
                }
                return (destination, operation)
            }
            let originalBinURL: URL?
            do {
                originalBinURL = try trash(url)
            } catch {
                throw FileOperationError.copiedButOriginalKept(url.lastPathComponent)
            }
            let operation = UndoableOperation(label: "Move") {
                if let originalBinURL {
                    try FileOperations().restoreFromBin(originalBinURL, to: url)
                }
                var resultingURL: NSURL?
                try FileManager.default.trashItem(at: destination, resultingItemURL: &resultingURL)
            }
            return (destination, operation)
        }

        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        let operation = UndoableOperation(label: "Move") {
            guard !FileManager.default.fileExists(atPath: url.path) else {
                throw FileOperationError.undoDestinationOccupied(url.lastPathComponent)
            }
            try FileManager.default.moveItem(at: destination, to: url)
        }
        return (destination, operation)
    }

    func renameUndoable(_ url: URL, to newName: String) throws -> (URL, UndoableOperation) {
        let renamed = try rename(url, to: newName)
        let original = url.lastPathComponent
        let operation = UndoableOperation(label: "Rename") {
            _ = try FileOperations().rename(renamed, to: original)
        }
        return (renamed, operation)
    }

    func trashUndoable(_ url: URL) throws -> UndoableOperation? {
        guard let binURL = try trash(url) else { return nil }
        return UndoableOperation(label: "Move to Bin") {
            try FileOperations().restoreFromBin(binURL, to: url)
        }
    }
}
