import CryptoKit
import Darwin
import Foundation

struct FileReplacementPreconditions: Sendable {
    let sourceIdentity: FileIdentity
    let destinationIdentity: FileIdentity
    let sourceSnapshot: FileOperationSnapshot
    let destinationSnapshot: FileOperationSnapshot
}

/// Metadata fingerprint for a created item and every descendant of a directory.
struct FileOperationSnapshot: Equatable, Sendable {
    let rootIdentity: FileIdentity
    let digest: Data
}

extension FileOperations {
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
                String(identity.changeNanoseconds),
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

    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255
            && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains(where: { $0.value == 0 })
    }

    static func isAlreadyInFolder(_ itemURL: URL, in folderURL: URL) -> Bool {
        itemURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            == folderURL.resolvingSymlinksInPath().standardizedFileURL
    }

    static func validateTransfer(_ sourceURL: URL, into destinationFolder: URL) throws {
        var destinationIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destinationFolder.path, isDirectory: &destinationIsDirectory),
              destinationIsDirectory.boolValue else { throw FileOperationError.invalidTransfer }
        let sourcePath = sourceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let destinationPath = destinationFolder.resolvingSymlinksInPath().standardizedFileURL.path
        guard sourcePath != destinationPath else { throw FileOperationError.invalidTransfer }
        var sourceIdentity = stat()
        guard sourceURL.path.withCString({ lstat($0, &sourceIdentity) }) == 0 else {
            throw FileOperationError.failed("A source item is no longer available.")
        }
        var resolvedIdentity = stat()
        let sourceIsDirectory = sourceURL.path.withCString {
            stat($0, &resolvedIdentity) == 0 && resolvedIdentity.st_mode & S_IFMT == S_IFDIR
        }
        guard sourceIsDirectory else { return }
        let descendantPrefix = sourcePath == "/" ? "/" : sourcePath + "/"
        guard !destinationPath.hasPrefix(descendantPrefix) else { throw FileOperationError.invalidTransfer }
    }

    static func isSameVolume(_ sourceURL: URL, _ destinationURL: URL) throws -> Bool {
        let sourceVolume = try sourceURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let destinationVolume = try destinationURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        guard let sourceVolume, let destinationVolume else { return false }
        return sourceVolume.isEqual(destinationVolume)
    }
}

/// Device, inode, birth time, modification time, change time and size of a file system item.
/// Change time catches edits even when a caller restores the original modification timestamp.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let birthNanoseconds: Int64
    let modificationNanoseconds: Int64
    let changeNanoseconds: Int64
    let size: off_t
}

struct UndoableOperation: Sendable {
    let label: String
    let undo: @Sendable () async throws -> UndoableOperation
    let durableDescriptor: DurableUndoDescriptor?
    let durableJournalID: UUID?

    init(
        label: String,
        durableDescriptor: DurableUndoDescriptor? = nil,
        durableJournalID: UUID? = nil,
        undo: @escaping @Sendable () async throws -> UndoableOperation
    ) {
        self.label = label
        self.undo = undo
        self.durableDescriptor = durableDescriptor
        self.durableJournalID = durableJournalID
    }

    func withDurableJournalID(_ id: UUID) -> UndoableOperation {
        UndoableOperation(
            label: label,
            durableDescriptor: durableDescriptor,
            durableJournalID: id
        ) {
            try await self.undo().withDurableJournalID(id)
        }
    }

    static func grouped(label: String, operations: [UndoableOperation]) -> UndoableOperation {
        let descriptors = operations.compactMap(\.durableDescriptor)
        let durableDescriptor: DurableUndoDescriptor? = descriptors.count == operations.count
            ? .grouped(descriptors)
            : nil
        return UndoableOperation(label: label, durableDescriptor: durableDescriptor) {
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
            return grouped(label: label, operations: Array(inverses.reversed()))
        }
    }
}

extension FileOperations {
    static func createdItemUndoCommand(
        label: String,
        url: URL,
        snapshot expectedSnapshot: FileOperationSnapshot?,
        redo: @escaping @Sendable () throws -> URL
    ) -> UndoableOperation {
        if let descriptor = DurableUndoDescriptor.createdItem(
            outputURL: url,
            parentURL: url.deletingLastPathComponent(),
            snapshot: expectedSnapshot
        ) {
            return descriptor.makeUndoableOperation(label: label)
        }
        return UndoableOperation(label: label) {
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

}
