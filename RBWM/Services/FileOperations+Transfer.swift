import Darwin
import Foundation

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

private let rbwmCopyfileProgressCallback: copyfile_callback_t = { what, stage, state, src, _, ctx in

    guard let rawContext = ctx else { return COPYFILE_QUIT }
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

    let path = src.map { String(cString: $0) } ?? "<unknown-source>"
    context.report(sourcePath: path, cumulativeBytes: Int64(copied))
    return COPYFILE_CONTINUE
}

extension FileOperations {
    func transferReplacingUndoable(
        _ source: URL,
        into folder: URL,
        copy: Bool,
        preconditions: FileReplacementPreconditions,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws -> (URL, UndoableOperation) {
        try Self.validateTransfer(source, into: folder)
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        guard FileOperations.identity(of: source) == preconditions.sourceIdentity,
              FileOperations.identity(of: destination) == preconditions.destinationIdentity,
              FileOperations.operationSnapshot(of: source) == preconditions.sourceSnapshot,
              FileOperations.operationSnapshot(of: destination) == preconditions.destinationSnapshot else {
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

    static func replacementUndoCommand(
        newOperation: UndoableOperation,
        previousBinURL: URL,
        destination: URL
    ) -> UndoableOperation {
        let durableDescriptor: DurableUndoDescriptor?
        if let newDescriptor = newOperation.durableDescriptor,
           let restoreDescriptor = DurableUndoDescriptor.restoreBinnedItem(
               binItemURL: previousBinURL,
               to: destination
           ) {
            durableDescriptor = .grouped([newDescriptor, restoreDescriptor])
        } else {
            durableDescriptor = nil
        }
        return UndoableOperation(label: "Replace", durableDescriptor: durableDescriptor) {
            let redoNewItem = try await newOperation.undo()
            try FileOperations().restoreFromBin(previousBinURL, to: destination)
            guard let restoredIdentity = identity(of: destination) else {
                throw FileOperationError.failed("The restored destination could not be identified safely.")
            }

            let redoDescriptor: DurableUndoDescriptor?
            if let trashDescriptor = DurableUndoDescriptor.trashItem(destination),
               let redoNewDescriptor = redoNewItem.durableDescriptor {
                redoDescriptor = .grouped([trashDescriptor, redoNewDescriptor])
            } else {
                redoDescriptor = nil
            }
            return UndoableOperation(label: "Replace", durableDescriptor: redoDescriptor) {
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

    func copyUndoable(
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

    func moveOnSameVolumeUndoable(_ url: URL, into folder: URL) throws -> (URL, UndoableOperation) {
        let destination = try Self.uniqueDestination(for: url, in: folder)
        try Self.moveWithoutReplacing(url, to: destination)
        guard let identity = Self.identity(of: destination) else {
            throw FileOperationError.failed("The moved item could not be identified safely.")
        }
        let operation = Self.moveUndoCommand(label: "Move", from: destination, to: url, expectedIdentity: identity)
        return (destination, operation)
    }

    func moveAcrossVolumesUndoable(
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

    func crossVolumeMoveUndoCommand(
        originalURL: URL,
        destinationURL: URL,
        originalBinURL: URL?,
        copyIdentity: FileIdentity?,
        destinationFolder: URL
    ) -> UndoableOperation {
        let durableDescriptor = DurableUndoDescriptor.crossVolumeMove(
            originalURL: originalURL,
            originalBinURL: originalBinURL,
            destinationURL: destinationURL,
            destinationFolder: destinationFolder
        )
        if let durableDescriptor {
            // Use the same checked executor for native UndoManager and relaunch recovery.
            return durableDescriptor.makeUndoableOperation(label: "Move")
        }
        return UndoableOperation(label: "Move") {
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

    static func uniqueDestination(for url: URL, in folder: URL) throws -> URL {
        try uniqueDestination(named: url.lastPathComponent, in: folder)
    }

    /// Uses lstat point-lookups instead of materializing a whole directory listing.
    /// lstat also sees dangling symlinks and follows the volume's case-sensitivity rules.
    static func uniqueDestination(named name: String, in folder: URL) throws -> URL {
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
    static func copyItemWithProgress(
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

}
