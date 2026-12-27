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

/// Carries exact successful data-write deltas from Apple's native copyfile callback into the app queue.
private final class CopyfileProgressContext: @unchecked Sendable {
    private let onBytesCopied: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var copiedBySource: [String: Int64] = [:]
    private var pendingBytes: Int64 = 0
    private var lastEmission = DispatchTime.now().uptimeNanoseconds
    private var callbackErrorCode: Int32?

    private let emissionThreshold: Int64 = 1_048_576
    private let emissionIntervalNanoseconds: UInt64 = 100_000_000

    init(onBytesCopied: @escaping @Sendable (Int64) -> Void) {
        self.onBytesCopied = onBytesCopied
    }

    func report(sourcePath: String, cumulativeBytes: Int64) {
        guard cumulativeBytes >= 0 else { return }
        lock.lock()
        let previous = copiedBySource[sourcePath, default: 0]
        let delta = cumulativeBytes >= previous
            ? cumulativeBytes - previous
            : cumulativeBytes
        copiedBySource[sourcePath] = cumulativeBytes
        pendingBytes = pendingBytes > Int64.max - delta
            ? Int64.max
            : pendingBytes + delta

        let now = DispatchTime.now().uptimeNanoseconds
        let shouldEmit = pendingBytes >= emissionThreshold
            || now - lastEmission >= emissionIntervalNanoseconds
        let emitted = shouldEmit ? pendingBytes : 0
        if shouldEmit {
            pendingBytes = 0
            lastEmission = now
        }
        lock.unlock()

        if emitted > 0 { onBytesCopied(emitted) }
    }

    /// Flushes the final partial chunk so the reported count never loses buffered bytes.
    func flush() {
        lock.lock()
        let emitted = pendingBytes
        pendingBytes = 0
        lastEmission = DispatchTime.now().uptimeNanoseconds
        lock.unlock()
        if emitted > 0 { onBytesCopied(emitted) }
    }

    func recordCallbackError(_ code: Int32) {
        lock.lock()
        callbackErrorCode = code
        lock.unlock()
    }

    var errorCode: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return callbackErrorCode
    }
}

private let rbwmCopyfileProgressCallback: copyfile_callback_t = {
    what, stage, state, sourcePath, _, rawContext in

    guard let rawContext else { return COPYFILE_QUIT }
    let context = Unmanaged<CopyfileProgressContext>
        .fromOpaque(rawContext)
        .takeUnretainedValue()

    if stage == COPYFILE_ERR {
        context.recordCallbackError(errno)
        return COPYFILE_QUIT
    }

    guard what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS else {
        return COPYFILE_CONTINUE
    }

    var copied: off_t = 0
    guard copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0 else {
        return COPYFILE_CONTINUE
    }

    let path = sourcePath.map { String(cString: $0) } ?? "<unknown-source>"
    context.report(sourcePath: path, cumulativeBytes: Int64(copied))
    return COPYFILE_CONTINUE
}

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

    func duplicate(
        _ url: URL,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws -> URL {
        let parent = url.deletingLastPathComponent()
        var collisionRetries = 0
        while true {
            let destination = try Self.uniqueDestination(for: url, in: parent)
            do {
                try Self.copyItemSafely(url, to: destination, onBytesCopied: onBytesCopied)
                return destination
            } catch FileOperationError.nameInUse(let name) {
                guard collisionRetries < 7 else { throw FileOperationError.nameInUse(name) }
                collisionRetries += 1
            }
        }
    }

    func compress(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let baseName = isDirectory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let proposedName = "\(baseName).zip"
        let stagingDirectory = try Self.makeStagingDirectory(in: parent, prefix: ".rbwm-archive-stage-")
        defer { Self.discard(stagingDirectory) }

        let staging = stagingDirectory.appendingPathComponent("archive.zip")
        try Self.createArchive(from: url, at: staging, keepParent: isDirectory)
        var collisionRetries = 0
        while true {
            let destination = try Self.uniqueDestination(named: proposedName, in: parent)
            do {
                try Self.moveWithoutReplacing(staging, to: destination)
                return destination
            } catch FileOperationError.nameInUse(let name) {
                guard collisionRetries < 7 else { throw FileOperationError.nameInUse(name) }
                collisionRetries += 1
            } catch {
                throw FileOperationError.failed(
                    "The archive was created, but could not be safely placed: \(error.localizedDescription)"
                )
            }
        }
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

    func transfer(
        _ url: URL,
        into folder: URL,
        copy: Bool,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws -> URL {
        try Self.validateTransfer(url, into: folder)
        let sameVolume = try Self.isSameVolume(url, folder)
        var collisionRetries = 0
        while true {
            let destination = try Self.uniqueDestination(for: url, in: folder)
            do {
                if copy || !sameVolume {
                    try Self.copyItemSafely(url, to: destination, verify: !copy, onBytesCopied: onBytesCopied)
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
            } catch FileOperationError.nameInUse(let name) {
                guard collisionRetries < 7 else { throw FileOperationError.nameInUse(name) }
                collisionRetries += 1
            }
        }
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

    /// Stable filesystem metadata used to reject undo when the item changed after the operation.
    static func identity(of url: URL) -> FileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let birth = Int64(info.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_birthtimespec.tv_nsec)
        let modification = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_mtimespec.tv_nsec)
        let change = Int64(info.st_ctimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_ctimespec.tv_nsec)
        return FileIdentity(
            device: info.st_dev,
            inode: info.st_ino,
            birthNanoseconds: birth,
            modificationNanoseconds: modification,
            changeNanoseconds: change,
            size: info.st_size
        )
    }

    private static func moveUndoCommand(
        label: String,
        from currentURL: URL,
        to alternateURL: URL,
        expectedIdentity: FileIdentity?
    ) -> UndoableOperation {
        let durableDescriptor = DurableUndoDescriptor.move(
            item: currentURL, to: alternateURL, expectedIdentity: expectedIdentity
        )
        return UndoableOperation(label: label, durableDescriptor: durableDescriptor) {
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
        let durableDescriptor = DurableUndoDescriptor.rename(
            item: currentURL, targetName: targetName, expectedIdentity: expectedIdentity
        )
        return UndoableOperation(label: "Rename", durableDescriptor: durableDescriptor) {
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
        var collisionRetries = 0
        while true {
            let destination = try Self.uniqueDestination(named: "Untitled.txt", in: parent)
            do {
                return try createFileUndoable(named: destination.lastPathComponent, in: parent)
            } catch FileOperationError.nameInUse(let name) {
                guard collisionRetries < 7 else { throw FileOperationError.nameInUse(name) }
                collisionRetries += 1
            }
        }
    }

    func duplicateUndoable(
        _ url: URL,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws -> (URL, UndoableOperation) {
        let duplicateURL = try duplicate(url, onBytesCopied: onBytesCopied)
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

    func transferUndoable(
        _ url: URL,
        into folder: URL,
        copy: Bool,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws -> (URL, UndoableOperation) {
        try Self.validateTransfer(url, into: folder)
        var collisionRetries = 0
        while true {
            do {
                if copy {
                    return try copyUndoable(url, into: folder, onBytesCopied: onBytesCopied)
                }
                return try Self.isSameVolume(url, folder)
                    ? moveOnSameVolumeUndoable(url, into: folder)
                    : moveAcrossVolumesUndoable(url, into: folder, onBytesCopied: onBytesCopied)
            } catch FileOperationError.nameInUse(let name) {
                guard collisionRetries < 7 else { throw FileOperationError.nameInUse(name) }
                collisionRetries += 1
            }
        }
    }


    /// Replaces an existing destination without destroying it. The displaced item is moved
    /// to the macOS Bin first, and the returned inverse restores it after undoing the new item.
    func transferReplacingUndoable(
        _ source: URL,
        into folder: URL,
        copy: Bool,
        expectedSourceIdentity: FileIdentity,
        expectedDestinationIdentity: FileIdentity,
        expectedSourceSnapshot: FileOperationSnapshot,
        expectedDestinationSnapshot: FileOperationSnapshot,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws -> (URL, UndoableOperation) {
        try Self.validateTransfer(source, into: folder)
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        guard FileOperations.identity(of: source) == expectedSourceIdentity,
              FileOperations.identity(of: destination) == expectedDestinationIdentity,
              FileOperations.operationSnapshot(of: source) == expectedSourceSnapshot,
              FileOperations.operationSnapshot(of: destination) == expectedDestinationSnapshot else {
            throw FileOperationError.failed(
                "A source or destination changed after conflict review. The replacement was not started."
            )
        }
        var metadata = stat()
        guard destination.path.withCString({ lstat($0, &metadata) }) == 0 else {
            throw FileOperationError.failed(
                "The existing destination disappeared after conflict review. The replacement was not started."
            )
        }
        guard let previousBinURL = try trash(destination) else {
            throw FileOperationError.failed("The existing destination could not be preserved in the macOS Bin.")
        }

        do {
            let (publishedURL, newOperation) = try transferUndoable(
                source, into: folder, copy: copy, onBytesCopied: onBytesCopied
            )
            let replacementUndo = Self.replacementUndoCommand(
                newOperation: newOperation,
                previousBinURL: previousBinURL,
                destination: publishedURL
            )
            return (publishedURL, replacementUndo)
        } catch {
            do {
                try restoreFromBin(previousBinURL, to: destination)
            } catch {
                throw FileOperationError.failed(
                    "The replacement failed: \(error.localizedDescription). The original destination remains in the macOS Bin at \(previousBinURL.path)."
                )
            }
            throw error
        }
    }

    private static func replacementUndoCommand(
        newOperation: UndoableOperation,
        previousBinURL: URL,
        destination: URL
    ) -> UndoableOperation {
        UndoableOperation(label: "Replace") {
            let redoNewItem = try await newOperation.undo()
            try FileOperations().restoreFromBin(previousBinURL, to: destination)
            guard let restoredIdentity = identity(of: destination) else {
                throw FileOperationError.failed("The restored destination could not be identified safely.")
            }

            return UndoableOperation(label: "Replace") {
                guard identity(of: destination) == restoredIdentity else {
                    throw FileOperationError.failed(
                        "\(destination.lastPathComponent) changed after undo, so replacement redo was skipped."
                    )
                }
                guard let displacedBinURL = try FileOperations().trash(destination) else {
                    throw FileOperationError.failed("The previous destination could not be preserved for redo.")
                }
                do {
                    let nextUndo = try await redoNewItem.undo()
                    return replacementUndoCommand(
                        newOperation: nextUndo,
                        previousBinURL: displacedBinURL,
                        destination: destination
                    )
                } catch {
                    try? FileOperations().restoreFromBin(displacedBinURL, to: destination)
                    throw error
                }
            }
        }
    }

    private func copyUndoable(
        _ url: URL,
        into folder: URL,
        onBytesCopied: @escaping @Sendable (Int64) -> Void
    ) throws -> (URL, UndoableOperation) {
        let destination = try Self.uniqueDestination(for: url, in: folder)
        try Self.copyItemSafely(url, to: destination, onBytesCopied: onBytesCopied)
        guard let snapshot = Self.operationSnapshot(of: destination) else {
            throw FileOperationError.failed("The copy was created, but its contents could not be safely indexed for Undo. Both copies were kept.")
        }
        let durableDescriptor = DurableUndoDescriptor.copyCreated(
            output: destination,
            source: url,
            destinationFolder: folder,
            snapshot: snapshot
        )
        let operation: UndoableOperation
        if let durableDescriptor {
            operation = durableDescriptor.makeUndoableOperation(label: "Copy")
        } else {
            operation = Self.createdItemUndoCommand(
                label: "Copy",
                url: destination,
                snapshot: snapshot,
                redo: { try FileOperations().transfer(url, into: folder, copy: true) }
            )
        }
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

    private func moveAcrossVolumesUndoable(
        _ url: URL,
        into folder: URL,
        onBytesCopied: @escaping @Sendable (Int64) -> Void
    ) throws -> (URL, UndoableOperation) {
        guard let originalIdentity = Self.identity(of: url) else {
            throw FileOperationError.failed("The original could not be identified safely, so the move was not completed.")
        }
        let destination = try Self.uniqueDestination(for: url, in: folder)
        try Self.copyItemSafely(url, to: destination, verify: true, onBytesCopied: onBytesCopied)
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
        try uniqueDestination(named: url.lastPathComponent, in: folder)
    }

    /// Uses lstat point-lookups instead of materializing a whole directory listing.
    /// lstat also sees dangling symlinks and follows the volume's case-sensitivity rules.
    private static func uniqueDestination(named name: String, in folder: URL) throws -> URL {
        let extensionName = (name as NSString).pathExtension
        let baseName = (name as NSString).deletingPathExtension
        var copyIndex = 0

        while true {
            let candidateName: String
            if copyIndex == 0 {
                candidateName = name
            } else {
                let suffix = copyIndex == 1 ? " copy" : " copy \(copyIndex)"
                candidateName = extensionName.isEmpty
                    ? baseName + suffix
                    : baseName + suffix + "." + extensionName
            }

            let candidate = folder.appendingPathComponent(candidateName)
            var metadata = stat()
            let status = candidate.path.withCString { lstat($0, &metadata) }
            if status == 0 {
                copyIndex += 1
                continue
            }

            let errorCode = errno
            guard errorCode == ENOENT else {
                throw FileOperationError.failed(
                    "Could not check the destination name \(candidateName): \(String(cString: strerror(errorCode)))"
                )
            }
            return candidate
        }
    }

    /// Copies into an operation-owned staging directory, then publishes with an atomic no-replace move.
    /// A destination created by another process is never removed when publication loses a race.
    private static func copyItemWithProgress(
        _ source: URL,
        to destination: URL,
        onBytesCopied: @escaping @Sendable (Int64) -> Void
    ) throws {
        guard let state = copyfile_state_alloc() else {
            throw FileOperationError.failed("macOS could not allocate a file-copy progress state.")
        }
        defer { _ = copyfile_state_free(state) }

        let context = CopyfileProgressContext(onBytesCopied: onBytesCopied)
        let opaqueContext = Unmanaged.passUnretained(context).toOpaque()
        guard copyfile_state_set(
            state,
            UInt32(COPYFILE_STATE_STATUS_CTX),
            UnsafeRawPointer(opaqueContext)
        ) == 0 else {
            throw FileOperationError.failed("macOS could not configure the file-copy progress context.")
        }

        let callbackPointer = unsafeBitCast(
            rbwmCopyfileProgressCallback,
            to: UnsafeRawPointer.self
        )
        guard copyfile_state_set(
            state,
            UInt32(COPYFILE_STATE_STATUS_CB),
            callbackPointer
        ) == 0 else {
            throw FileOperationError.failed("macOS could not configure the file-copy callback.")
        }

        // COPYFILE_ALL preserves macOS data and metadata; RECURSIVE covers directory trees,
        // EXCL prevents an unexpected staging collision from being overwritten, and NOFOLLOW
        // copies a source symbolic link itself rather than traversing its target.
        let flags = UInt32(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC)
        let result = source.path.withCString { sourcePath in
            destination.path.withCString { destinationPath in
                copyfile(sourcePath, destinationPath, state, flags)
            }
        }
        context.flush()
        guard result == 0 else {
            let systemError = errno
            let code = systemError == ECANCELED
                ? (context.errorCode ?? systemError)
                : systemError
            throw FileOperationError.failed(
                "Copy failed: \(String(cString: strerror(code)))."
            )
        }
    }

    static func copyItemSafely(
        _ source: URL,
        to destination: URL,
        verify: Bool = false,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws {
        let stagingDirectory = try Self.makeStagingDirectory(
            in: destination.deletingLastPathComponent(),
            prefix: ".rbwm-copy-stage-"
        )
        defer { discard(stagingDirectory) }

        let stagedItem = stagingDirectory.appendingPathComponent(source.lastPathComponent)
        try Self.copyItemWithProgress(
            source,
            to: stagedItem,
            onBytesCopied: onBytesCopied
        )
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
