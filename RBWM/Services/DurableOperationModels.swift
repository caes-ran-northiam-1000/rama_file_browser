import Foundation

/// Bookmark bytes are kept in the owner-only Application Support store. A security-scoped
/// bookmark is preferred; an ordinary bookmark is recorded explicitly for this unsandboxed build.
struct FileAccessBookmark: Codable, Equatable, Sendable {
    let data: Data
    let hasSecurityScope: Bool

    static func capture(_ url: URL) throws -> FileAccessBookmark {
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            return FileAccessBookmark(data: bookmark, hasSecurityScope: true)
        } catch {
            let bookmark = try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            return FileAccessBookmark(data: bookmark, hasSecurityScope: false)
        }
    }

    func resolve() throws -> ResolvedFileAccess {
        var isStale = false
        let options: URL.BookmarkResolutionOptions = hasSecurityScope ? [.withSecurityScope] : []
        let url = try URL(
            resolvingBookmarkData: data,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        guard !isStale else {
            throw DurableOperationError.staleBookmark
        }
        let didStart = url.startAccessingSecurityScopedResource()
        guard !hasSecurityScope || didStart else {
            throw DurableOperationError.accessUnavailable
        }
        return ResolvedFileAccess(url: url, didStartAccessing: didStart)
    }
}

/// Holds a security scope for as long as the resolved URL is in use.
final class ResolvedFileAccess: @unchecked Sendable {
    let url: URL
    private let didStartAccessing: Bool

    init(url: URL, didStartAccessing: Bool) {
        self.url = url
        self.didStartAccessing = didStartAccessing
    }

    deinit {
        if didStartAccessing {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

enum DurableOperationError: Error, LocalizedError, Equatable {
    case staleBookmark
    case accessUnavailable
    case sourceChanged
    case destinationChanged
    case itemChanged
    case destinationOccupied
    case unsupportedOperation
    case undoNeedsReview
    case staleUndoAction

    var errorDescription: String? {
        switch self {
        case .staleBookmark:
            "A saved file-access bookmark is stale. Re-select the item to grant access again."
        case .accessUnavailable:
            "macOS did not grant access to the saved location. Re-select it in Finder."
        case .sourceChanged:
            "The source changed after this operation was saved. It was not copied."
        case .destinationChanged:
            "The destination folder changed after this operation was saved. The operation was not resumed."
        case .itemChanged:
            "The item changed after the original operation. Undo was not applied."
        case .destinationOccupied:
            "The original destination is occupied. No existing item was overwritten."
        case .unsupportedOperation:
            "This operation does not have a safe restart-persistent inverse."
        case .undoNeedsReview:
            "This undo operation was interrupted or previously failed. Review the filesystem before trying it again."
        case .staleUndoAction:
            "This native Undo/Redo action is out of date. Open Tools → Operation Recovery to use the current saved action."
        }
    }
}

/// Codable form of the filesystem identity used by the normal in-session safety checks.
struct PersistedFileIdentity: Codable, Equatable, Sendable {
    let device: Int64
    let inode: UInt64
    let birthNanoseconds: Int64
    let modificationNanoseconds: Int64
    let changeNanoseconds: Int64
    let size: Int64

    init(_ identity: FileIdentity) {
        device = Int64(identity.device)
        inode = UInt64(identity.inode)
        birthNanoseconds = identity.birthNanoseconds
        modificationNanoseconds = identity.modificationNanoseconds
        changeNanoseconds = identity.changeNanoseconds
        size = Int64(identity.size)
    }

    func matches(_ url: URL) -> Bool {
        guard let current = FileOperations.identity(of: url) else { return false }
        return self == PersistedFileIdentity(current)
    }

    /// Directory contents legitimately change during multi-item operations. Parent checks
    /// therefore validate the directory object, not its mutable size/mtime/ctime.
    func matchesStableContainer(_ url: URL) -> Bool {
        guard let current = FileOperations.identity(of: url) else { return false }
        let actual = PersistedFileIdentity(current)
        return device == actual.device
            && inode == actual.inode
            && birthNanoseconds == actual.birthNanoseconds
    }
}

struct PersistedFileOperationSnapshot: Codable, Equatable, Sendable {
    let rootIdentity: PersistedFileIdentity
    let digest: Data

    init(_ snapshot: FileOperationSnapshot) {
        rootIdentity = PersistedFileIdentity(snapshot.rootIdentity)
        digest = snapshot.digest
    }

    func matches(_ url: URL) -> Bool {
        guard let current = FileOperations.operationSnapshot(of: url) else { return false }
        return self == PersistedFileOperationSnapshot(current)
    }
}

enum DurableCopyItemState: String, Codable, Equatable, Sendable {
    case pending
    case inProgress
    case completed
    case failed
    case needsReview
}

enum DurableCopyJobState: String, Codable, Equatable, Sendable {
    case queued
    case running
    case interrupted
    case completed
    case dismissed
}

enum DurableCopyReviewReason: String, Codable, Equatable, Sendable {
    case sourceChanged
    case destinationChanged
    case accessUnavailable
    case interrupted
    case ambiguousOutcome

    var explanation: String {
        switch self {
        case .sourceChanged:
            "The source item or one of its contents changed after the batch was saved."
        case .destinationChanged:
            "The destination folder is no longer the same folder recorded by the batch."
        case .accessUnavailable:
            "The saved location could not be accessed. Re-select it in Finder to grant access."
        case .interrupted:
            "The app stopped while this item was being processed. Its publish result is unknown."
        case .ambiguousOutcome:
            "The transfer ended without a verifiable completion result. Inspect the destination before retrying."
        }
    }

    static func classify(_ error: Error) -> DurableCopyReviewReason {
        guard let durableError = error as? DurableOperationError else { return .ambiguousOutcome }
        switch durableError {
        case .sourceChanged, .itemChanged:
            return .sourceChanged
        case .destinationChanged, .destinationOccupied:
            return .destinationChanged
        case .staleBookmark, .accessUnavailable:
            return .accessUnavailable
        case .unsupportedOperation, .undoNeedsReview, .staleUndoAction:
            return .ambiguousOutcome
        }
    }
}

struct DurableCopyItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let displayName: String?
    let sourceBookmark: FileAccessBookmark
    let sourceIdentity: PersistedFileIdentity
    let sourceSnapshot: PersistedFileOperationSnapshot?
    let destinationFolderBookmark: FileAccessBookmark
    let destinationFolderIdentity: PersistedFileIdentity
    var state: DurableCopyItemState
    var reviewReason: DurableCopyReviewReason?
    var outputBookmark: FileAccessBookmark?
    var outputIdentity: PersistedFileIdentity?
}

struct DurableCopyJob: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    var state: DurableCopyJobState
    var items: [DurableCopyItem]

    var pendingCount: Int {
        items.filter { $0.state == .pending }.count
    }

    var needsReviewCount: Int {
        items.filter { $0.state == .needsReview || $0.state == .failed }.count
    }

    var completedCount: Int {
        items.filter { $0.state == .completed }.count
    }
}

enum DurableUndoDirection: String, Codable, Equatable, Sendable {
    case undo
    case redo

    var toggled: DurableUndoDirection { self == .undo ? .redo : .undo }
}

/// Only these known operations can be reconstructed after relaunch.
/// Arbitrary Swift closures are never serialized or executed from disk.
enum DurableUndoDescriptor: Codable, Equatable, Sendable {
    case rename(
        item: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case move(
        item: FileAccessBookmark,
        itemParentIdentity: PersistedFileIdentity?,
        targetParent: FileAccessBookmark,
        targetParentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case copyCreated(
        output: FileAccessBookmark,
        source: FileAccessBookmark,
        sourceIdentity: PersistedFileIdentity,
        destinationFolder: FileAccessBookmark,
        destinationFolderIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    )
    case restoreBinnedCopy(
        binItem: FileAccessBookmark,
        source: FileAccessBookmark,
        sourceIdentity: PersistedFileIdentity,
        destinationFolder: FileAccessBookmark,
        destinationFolderIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case restoreBinnedItem(
        binItem: FileAccessBookmark,
        originalParent: FileAccessBookmark,
        originalParentIdentity: PersistedFileIdentity,
        originalName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case trashItem(
        item: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        expectedIdentity: PersistedFileIdentity
    )
    case createdItem(
        output: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    )
    case restoreCreatedItemFromBin(
        binItem: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    )
    case grouped([DurableUndoDescriptor])

    static func rename(item url: URL, targetName: String, expectedIdentity: FileIdentity?) -> DurableUndoDescriptor? {
        guard let expectedIdentity,
              let parentIdentity = FileOperations.identity(of: url.deletingLastPathComponent()),
              let bookmark = try? FileAccessBookmark.capture(url) else { return nil }
        return .rename(
            item: bookmark,
            parentIdentity: PersistedFileIdentity(parentIdentity),
            targetName: targetName,
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func move(item url: URL, to alternateURL: URL, expectedIdentity: FileIdentity?) -> DurableUndoDescriptor? {
        let currentParentURL = url.deletingLastPathComponent()
        let targetParentURL = alternateURL.deletingLastPathComponent()
        guard let expectedIdentity,
              let currentParentIdentity = FileOperations.identity(of: currentParentURL),
              let targetParentIdentity = FileOperations.identity(of: targetParentURL),
              let itemBookmark = try? FileAccessBookmark.capture(url),
              let parentBookmark = try? FileAccessBookmark.capture(targetParentURL) else {
            return nil
        }
        return .move(
            item: itemBookmark,
            itemParentIdentity: PersistedFileIdentity(currentParentIdentity),
            targetParent: parentBookmark,
            targetParentIdentity: PersistedFileIdentity(targetParentIdentity),
            targetName: alternateURL.lastPathComponent,
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func restoreBinnedItem(binItemURL: URL, to originalURL: URL) -> DurableUndoDescriptor? {
        let parentURL = originalURL.deletingLastPathComponent()
        guard let expectedIdentity = FileOperations.identity(of: binItemURL),
              let parentIdentity = FileOperations.identity(of: parentURL),
              let binBookmark = try? FileAccessBookmark.capture(binItemURL),
              let parentBookmark = try? FileAccessBookmark.capture(parentURL) else { return nil }
        return .restoreBinnedItem(
            binItem: binBookmark,
            originalParent: parentBookmark,
            originalParentIdentity: PersistedFileIdentity(parentIdentity),
            originalName: originalURL.lastPathComponent,
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func trashItem(_ url: URL) -> DurableUndoDescriptor? {
        let parentURL = url.deletingLastPathComponent()
        guard let expectedIdentity = FileOperations.identity(of: url),
              let parentIdentity = FileOperations.identity(of: parentURL),
              let itemBookmark = try? FileAccessBookmark.capture(url) else { return nil }
        return .trashItem(
            item: itemBookmark,
            parentIdentity: PersistedFileIdentity(parentIdentity),
            expectedIdentity: PersistedFileIdentity(expectedIdentity)
        )
    }

    static func createdItem(
        outputURL: URL,
        parentURL: URL,
        snapshot: FileOperationSnapshot?
    ) -> DurableUndoDescriptor? {
        guard let snapshot,
              let parentIdentity = FileOperations.identity(of: parentURL),
              let outputBookmark = try? FileAccessBookmark.capture(outputURL),
              let parentBookmark = try? FileAccessBookmark.capture(parentURL) else { return nil }
        return .createdItem(
            output: outputBookmark,
            parent: parentBookmark,
            parentIdentity: PersistedFileIdentity(parentIdentity),
            outputName: outputURL.lastPathComponent,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }

    static func crossVolumeMove(
        originalURL: URL,
        originalBinURL: URL?,
        destinationURL: URL,
        destinationFolder: URL
    ) -> DurableUndoDescriptor? {
        guard let originalBinURL,
              let destinationSnapshot = FileOperations.operationSnapshot(of: destinationURL),
              let createdDestination = createdItem(
                outputURL: destinationURL,
                parentURL: destinationFolder,
                snapshot: destinationSnapshot
              ),
              let restoreOriginal = restoreBinnedItem(
                binItemURL: originalBinURL,
                to: originalURL
              ) else { return nil }
        return .grouped([createdDestination, restoreOriginal])
    }

    static func copyCreated(
        output: URL,
        source: URL,
        destinationFolder: URL,
        snapshot: FileOperationSnapshot?
    ) -> DurableUndoDescriptor? {
        guard let snapshot,
              let sourceIdentity = FileOperations.identity(of: source),
              let destinationIdentity = FileOperations.identity(of: destinationFolder),
              let outputBookmark = try? FileAccessBookmark.capture(output),
              let sourceBookmark = try? FileAccessBookmark.capture(source),
              let destinationBookmark = try? FileAccessBookmark.capture(destinationFolder) else {
            return nil
        }
        return .copyCreated(
            output: outputBookmark,
            source: sourceBookmark,
            sourceIdentity: PersistedFileIdentity(sourceIdentity),
            destinationFolder: destinationBookmark,
            destinationFolderIdentity: PersistedFileIdentity(destinationIdentity),
            outputName: output.lastPathComponent,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }
}

enum DurableUndoExecutionState: String, Codable, Equatable, Sendable {
    case ready
    case applying
    case needsReview
}

struct DurableUndoEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var label: String
    var direction: DurableUndoDirection
    var descriptor: DurableUndoDescriptor
    let createdAt: Date
    var updatedAt: Date
    // Optional to keep journals written by earlier versions decodable.
    var executionState: DurableUndoExecutionState?

    var effectiveExecutionState: DurableUndoExecutionState {
        executionState ?? .ready
    }
}
