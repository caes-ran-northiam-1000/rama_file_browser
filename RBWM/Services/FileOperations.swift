import CryptoKit
import Darwin
import Foundation
import os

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
        // The check above gives the friendly message. The move itself refuses to replace anything
        // that appears between the check and the move.
        try Self.moveWithoutReplacing(url, to: destination)
        return destination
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
            Self.discard(destination)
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
        try Self.copyItemSafely(url, to: destination)
        return destination
    }

    func compress(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let baseName = isDirectory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let destination = parent.appendingPathComponent(uniqueName("\(baseName).zip", existing: existing))
        let stagingDirectory = try Self.makeStagingDirectory(in: parent, prefix: ".rbwm-archive-stage-")
        defer { Self.discard(stagingDirectory) }

        let staging = stagingDirectory.appendingPathComponent("archive.zip")
        try Self.createArchive(from: url, at: staging, keepParent: isDirectory)
        do {
            try Self.moveWithoutReplacing(staging, to: destination)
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
        if copy || !sameVolume {
            try Self.copyItemSafely(url, to: destination, verify: !copy)
            if copy { return destination }
            // Preserve both copies if the original cannot be sent to the Bin.
            do {
                _ = try trash(url)
            } catch {
                throw FileOperationError.copiedButOriginalKept(url.lastPathComponent)
            }
            return destination
        }
        try Self.moveWithoutReplacing(url, to: destination)
        return destination
    }

    /// Moves `source` to `destination` only if nothing exists there. On one volume the check and the move are
    /// a single atomic rename (RENAME_EXCL). Across volumes, a guarded move is used.
    static func moveWithoutReplacing(_ source: URL, to destination: URL) throws {
        let result = source.path.withCString { from in
            destination.path.withCString { toPath in
                Darwin.renamex_np(from, toPath, UInt32(RENAME_EXCL))
            }
        }
        guard result != 0 else { return }
        switch errno {
        case EEXIST:
            throw FileOperationError.nameInUse(destination.lastPathComponent)
        case EXDEV:
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw FileOperationError.nameInUse(destination.lastPathComponent)
            }
            do {
                try FileManager.default.moveItem(at: source, to: destination)
            } catch {
                throw FileOperationError.failed(error.localizedDescription)
            }
        default:
            throw FileOperationError.failed(String(cString: strerror(errno)))
        }
    }

    /// Confirms a copy has the same entry count and total bytes as its source before the source is removed.
    /// On mismatch the partial copy is removed and the source is left alone.
    static func verifyCopy(source: URL, destination: URL) throws {
        guard tally(source) == tally(destination) else {
            discard(destination)
            throw FileOperationError.failed(
                "The copy of \(source.lastPathComponent) did not match the original, so the original was kept."
            )
        }
    }

    private struct Tally: Equatable {
        let entries: Int
        let bytes: Int64
    }

    private static func tally(_ url: URL) -> Tally {
        var entries = 1
        var bytes = byteCount(url)
        if let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey], options: []
        ) {
            for case let child as URL in enumerator {
                entries += 1
                bytes += byteCount(child)
            }
        }
        return Tally(entries: entries, bytes: bytes)
    }

    private static func byteCount(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    /// Removes a temporary or partial item. Runs during cleanup, so failures are logged rather than thrown.
    static func discard(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            logger.error("A temporary item could not be removed")
        }
    }

    private static let logger = Logger(subsystem: "com.rama.rbwm", category: "FileOperations")

    /// Device and inode of the item at `url`. Undo compares it with the value recorded at creation.
    static func identity(of url: URL) -> FileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let birth = Int64(info.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_birthtimespec.tv_nsec)
        let modification = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_mtimespec.tv_nsec)
        return FileIdentity(
            device: info.st_dev,
            inode: info.st_ino,
            birthNanoseconds: birth,
            modificationNanoseconds: modification,
            size: info.st_size
        )
    }


    /// Captures all descendants so undoing a folder operation cannot discard later nested edits.
    static func operationSnapshot(of url: URL) -> FileOperationSnapshot? {
        guard let rootIdentity = identity(of: url) else { return nil }
        var rootInfo = stat()
        guard lstat(url.path, &rootInfo) == 0 else { return nil }

        var entries: [(String, FileIdentity)] = [("", rootIdentity)]
        guard rootInfo.st_mode & S_IFMT == S_IFDIR else {
            return makeOperationSnapshot(rootIdentity: rootIdentity, entries: entries)
        }

        let rootPath = url.standardizedFileURL.path
        var enumerationFailed = false
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, _ in
                enumerationFailed = true
                return true
            }
        ) else {
            return nil
        }

        while let childURL = enumerator.nextObject() as? URL {
            guard let childIdentity = identity(of: childURL) else { return nil }
            let childPath = childURL.standardizedFileURL.path
            guard childPath.hasPrefix(rootPath + "/") else { return nil }
            entries.append((String(childPath.dropFirst(rootPath.count + 1)), childIdentity))
        }
        guard !enumerationFailed else { return nil }
        return makeOperationSnapshot(rootIdentity: rootIdentity, entries: entries)
    }

    private static func makeOperationSnapshot(
        rootIdentity: FileIdentity,
        entries: [(String, FileIdentity)]
    ) -> FileOperationSnapshot {
        var hasher = SHA256()
        for (path, identity) in entries.sorted(by: { $0.0 < $1.0 }) {
            hasher.update(data: Data(path.utf8))
            hasher.update(data: Data([0]))
            let metadata = [
                String(identity.device),
                String(identity.inode),
                String(identity.birthNanoseconds),
                String(identity.modificationNanoseconds),
                String(identity.size)
            ].joined(separator: "|")
            hasher.update(data: Data(metadata.utf8))
            hasher.update(data: Data([0xFF]))
        }
        return FileOperationSnapshot(rootIdentity: rootIdentity, digest: Data(hasher.finalize()))
    }

    /// Trashes an item created by an operation, but only while it is still that same item.
    /// Otherwise undo is refused, so it cannot remove something the user has since put in its place.
    static func trashIfUnchanged(_ url: URL, expected: FileIdentity?) throws {
        _ = try trashIfUnchangedReturningBinURL(url, expected: expected)
    }

    /// Returns the Bin URL so a multi-step undo can restore its earlier state if a later step fails.
    static func trashIfUnchangedReturningBinURL(_ url: URL, expected: FileIdentity?) throws -> URL? {
        guard let expected, identity(of: url) == expected else {
            throw FileOperationError.failed("\(url.lastPathComponent) changed after it was created, so undo was skipped.")
        }
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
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

/// Device, inode, and birth time of a file system item. Inode numbers can be reused after deletion,
/// so the birth time is part of the identity: a replacement file will not match the original.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let birthNanoseconds: Int64
    let modificationNanoseconds: Int64
    let size: off_t
}

/// Metadata fingerprint for a created item and every descendant of a directory.
struct FileOperationSnapshot: Equatable, Sendable {
    let rootIdentity: FileIdentity
    let digest: Data
}

struct UndoableOperation: Sendable {
    let label: String
    let undo: @Sendable () async throws -> UndoableOperation

    static func grouped(label: String, operations: [UndoableOperation]) -> UndoableOperation {
        UndoableOperation(label: label) {
            var inverses: [UndoableOperation] = []
            do {
                for operation in operations {
                    inverses.append(try await operation.undo())
                }
            } catch {
                for inverse in inverses.reversed() {
                    _ = try? await inverse.undo()
                }
                throw error
            }
            return grouped(label: label, operations: inverses)
        }
    }
}

extension FileOperations {
    private static func createdItemUndoCommand(
        label: String,
        url: URL,
        snapshot expectedSnapshot: FileOperationSnapshot?,
        redo: @escaping @Sendable () throws -> URL
    ) -> UndoableOperation {
        UndoableOperation(label: label) {
            guard let expectedSnapshot,
                  operationSnapshot(of: url) == expectedSnapshot else {
                throw FileOperationError.failed(
                    "\(url.lastPathComponent) changed after it was created, so undo was skipped."
                )
            }
            try trashIfUnchanged(url, expected: expectedSnapshot.rootIdentity)
            return UndoableOperation(label: label) {
                let recreatedURL = try redo()
                guard let recreatedSnapshot = operationSnapshot(of: recreatedURL) else {
                    throw FileOperationError.failed("The recreated item could not be identified for undo.")
                }
                return createdItemUndoCommand(
                    label: label,
                    url: recreatedURL,
                    snapshot: recreatedSnapshot,
                    redo: redo
                )
            }
        }
    }

    private static func moveUndoCommand(
        label: String,
        from currentURL: URL,
        to alternateURL: URL,
        expectedIdentity: FileIdentity?
    ) -> UndoableOperation {
        UndoableOperation(label: label) {
            guard let expectedIdentity, identity(of: currentURL) == expectedIdentity else {
                throw FileOperationError.failed(
                    "\(currentURL.lastPathComponent) changed after it was moved, so undo was skipped."
                )
            }
            guard !FileManager.default.fileExists(atPath: alternateURL.path) else {
                throw FileOperationError.undoDestinationOccupied(alternateURL.lastPathComponent)
            }
            try moveWithoutReplacing(currentURL, to: alternateURL)
            guard let movedIdentity = identity(of: alternateURL) else {
                throw FileOperationError.failed("The moved item could not be identified for undo.")
            }
            return moveUndoCommand(
                label: label,
                from: alternateURL,
                to: currentURL,
                expectedIdentity: movedIdentity
            )
        }
    }

    private static func renameUndoCommand(
        from currentURL: URL,
        to targetName: String,
        expectedIdentity: FileIdentity?
    ) -> UndoableOperation {
        UndoableOperation(label: "Rename") {
            guard let expectedIdentity, identity(of: currentURL) == expectedIdentity else {
                throw FileOperationError.failed(
                    "\(currentURL.lastPathComponent) changed after it was renamed, so undo was skipped."
                )
            }
            let previousName = currentURL.lastPathComponent
            let renamedURL = try FileOperations().rename(currentURL, to: targetName)
            guard let renamedIdentity = identity(of: renamedURL) else {
                throw FileOperationError.failed("The renamed item could not be identified for undo.")
            }
            return renameUndoCommand(
                from: renamedURL,
                to: previousName,
                expectedIdentity: renamedIdentity
            )
        }
    }

    private static func trashRestoredItemUndoCommand(
        originalURL: URL,
        expectedIdentity: FileIdentity?
    ) -> UndoableOperation {
        UndoableOperation(label: "Move to Bin") {
            guard let expectedIdentity, identity(of: originalURL) == expectedIdentity else {
                throw FileOperationError.failed(
                    "\(originalURL.lastPathComponent) changed after it was restored, so redo was skipped."
                )
            }
            guard let newBinURL = try FileOperations().trash(originalURL) else {
                throw FileOperationError.failed("The item could not be moved back to the Bin.")
            }
            return restoreFromBinUndoCommand(binURL: newBinURL, originalURL: originalURL)
        }
    }

    private static func restoreFromBinUndoCommand(binURL: URL, originalURL: URL) -> UndoableOperation {
        UndoableOperation(label: "Move to Bin") {
            try FileOperations().restoreFromBin(binURL, to: originalURL)
            guard let restoredIdentity = identity(of: originalURL) else {
                throw FileOperationError.failed("The restored item could not be identified safely.")
            }
            return trashRestoredItemUndoCommand(
                originalURL: originalURL,
                expectedIdentity: restoredIdentity
            )
        }
    }

    func createFolderUndoable(named name: String, in parent: URL) throws -> (URL, UndoableOperation) {
        let folder = try createFolder(named: name, in: parent)
        let snapshot = Self.operationSnapshot(of: folder)
        let operation = Self.createdItemUndoCommand(
            label: "New Folder",
            url: folder,
            snapshot: snapshot,
            redo: { try FileOperations().createFolder(named: name, in: parent) }
        )
        return (folder, operation)
    }

    func createFileUndoable(named name: String, in parent: URL) throws -> (URL, UndoableOperation) {
        let file = try createFile(named: name, in: parent)
        let snapshot = Self.operationSnapshot(of: file)
        let operation = Self.createdItemUndoCommand(
            label: "New File",
            url: file,
            snapshot: snapshot,
            redo: { try FileOperations().createFile(named: name, in: parent) }
        )
        return (file, operation)
    }

    func createTextFileUndoable(in parent: URL) throws -> (URL, UndoableOperation) {
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let name = uniqueName("Untitled.txt", existing: existing)
        return try createFileUndoable(named: name, in: parent)
    }

    func duplicateUndoable(_ url: URL) throws -> (URL, UndoableOperation) {
        let duplicateURL = try duplicate(url)
        let snapshot = Self.operationSnapshot(of: duplicateURL)
        let operation = Self.createdItemUndoCommand(
            label: "Duplicate",
            url: duplicateURL,
            snapshot: snapshot,
            redo: { try FileOperations().duplicate(url) }
        )
        return (duplicateURL, operation)
    }

    func compressUndoable(_ url: URL) throws -> (URL, UndoableOperation) {
        let archiveURL = try compress(url)
        let snapshot = Self.operationSnapshot(of: archiveURL)
        let operation = Self.createdItemUndoCommand(
            label: "Compress",
            url: archiveURL,
            snapshot: snapshot,
            redo: { try FileOperations().compress(url) }
        )
        return (archiveURL, operation)
    }

    func transferUndoable(_ url: URL, into folder: URL, copy: Bool) throws -> (URL, UndoableOperation) {
        try Self.validateTransfer(url, into: folder)
        if copy {
            return try copyUndoable(url, into: folder)
        }
        return try Self.isSameVolume(url, folder)
            ? moveOnSameVolumeUndoable(url, into: folder)
            : moveAcrossVolumesUndoable(url, into: folder)
    }

    private func copyUndoable(_ url: URL, into folder: URL) throws -> (URL, UndoableOperation) {
        let destination = try Self.uniqueDestination(for: url, in: folder)
        try Self.copyItemSafely(url, to: destination)
        guard let snapshot = Self.operationSnapshot(of: destination) else {
            throw FileOperationError.failed("The copy was created, but its contents could not be safely indexed for Undo. Both copies were kept.")
        }
        let operation = Self.createdItemUndoCommand(
            label: "Copy",
            url: destination,
            snapshot: snapshot,
            redo: { try FileOperations().transfer(url, into: folder, copy: true) }
        )
        return (destination, operation)
    }

    private func moveOnSameVolumeUndoable(_ url: URL, into folder: URL) throws -> (URL, UndoableOperation) {
        let destination = try Self.uniqueDestination(for: url, in: folder)
        try Self.moveWithoutReplacing(url, to: destination)
        guard let identity = Self.identity(of: destination) else {
            throw FileOperationError.failed("The moved item could not be identified safely.")
        }
        let operation = Self.moveUndoCommand(label: "Move", from: destination, to: url, expectedIdentity: identity)
        return (destination, operation)
    }

    private func moveAcrossVolumesUndoable(_ url: URL, into folder: URL) throws -> (URL, UndoableOperation) {
        guard let originalIdentity = Self.identity(of: url) else {
            throw FileOperationError.failed("The original could not be identified safely, so the move was not completed.")
        }
        let destination = try Self.uniqueDestination(for: url, in: folder)
        try Self.copyItemSafely(url, to: destination, verify: true)
        guard Self.identity(of: url) == originalIdentity else {
            throw FileOperationError.failed("The original changed during the copy. Both the original and copy were kept.")
        }
        guard let copyIdentity = Self.identity(of: destination) else {
            throw FileOperationError.failed("The copy was created, but could not be identified safely. The original was kept.")
        }

        let originalBinURL: URL?
        do {
            originalBinURL = try trash(url)
        } catch {
            // Preserve both copies if the source cannot be moved to the Bin.
            throw FileOperationError.copiedButOriginalKept(url.lastPathComponent)
        }

        let operation = crossVolumeMoveUndoCommand(
            originalURL: url,
            destinationURL: destination,
            originalBinURL: originalBinURL,
            copyIdentity: copyIdentity,
            destinationFolder: folder
        )
        return (destination, operation)
    }

    private func crossVolumeMoveUndoCommand(
        originalURL: URL,
        destinationURL: URL,
        originalBinURL: URL?,
        copyIdentity: FileIdentity?,
        destinationFolder: URL
    ) -> UndoableOperation {
        UndoableOperation(label: "Move") {
            let destinationBinURL = try Self.trashIfUnchangedReturningBinURL(
                destinationURL,
                expected: copyIdentity
            )
            do {
                if let originalBinURL {
                    try FileOperations().restoreFromBin(originalBinURL, to: originalURL)
                }
            } catch {
                if let destinationBinURL {
                    _ = try? FileOperations().restoreFromBin(destinationBinURL, to: destinationURL)
                }
                throw error
            }
            guard let restoredIdentity = Self.identity(of: originalURL) else {
                throw FileOperationError.failed("The restored original could not be identified safely.")
            }
            return UndoableOperation(label: "Move") {
                guard Self.identity(of: originalURL) == restoredIdentity else {
                    throw FileOperationError.failed(
                        "\(originalURL.lastPathComponent) changed after it was restored, so redo was skipped."
                    )
                }
                let (_, nextUndo) = try FileOperations().transferUndoable(
                    originalURL,
                    into: destinationFolder,
                    copy: false
                )
                return nextUndo
            }
        }
    }

    private static func uniqueDestination(for url: URL, in folder: URL) throws -> URL {
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let name = uniqueName(url.lastPathComponent, existing: existing)
        return folder.appendingPathComponent(name)
    }

    /// Copies into an operation-owned staging directory, then publishes with an atomic no-replace move.
    /// A destination created by another process is never removed when publication loses a race.
    static func copyItemSafely(_ source: URL, to destination: URL, verify: Bool = false) throws {
        let stagingDirectory = try Self.makeStagingDirectory(
            in: destination.deletingLastPathComponent(),
            prefix: ".rbwm-copy-stage-"
        )
        defer { discard(stagingDirectory) }

        let stagedItem = stagingDirectory.appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: source, to: stagedItem)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        if verify {
            try verifyCopy(source: source, destination: stagedItem)
        }
        try moveWithoutReplacing(stagedItem, to: destination)
    }

    func renameUndoable(_ url: URL, to newName: String) throws -> (URL, UndoableOperation) {
        let renamed = try rename(url, to: newName)
        let operation = Self.renameUndoCommand(
            from: renamed,
            to: url.lastPathComponent,
            expectedIdentity: Self.identity(of: renamed)
        )
        return (renamed, operation)
    }

    func trashUndoable(_ url: URL) throws -> UndoableOperation? {
        guard let binURL = try trash(url) else { return nil }
        return Self.restoreFromBinUndoCommand(binURL: binURL, originalURL: url)
    }
}
