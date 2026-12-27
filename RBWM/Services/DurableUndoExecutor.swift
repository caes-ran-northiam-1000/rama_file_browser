import Foundation

extension DurableUndoDescriptor {
    func makeUndoableOperation(label: String) -> UndoableOperation {
        UndoableOperation(label: label, durableDescriptor: self) {
            let inverse = try DurableUndoExecutor.apply(self)
            return inverse.makeUndoableOperation(label: label)
        }
    }
}

enum DurableUndoExecutor {
    static func apply(_ descriptor: DurableUndoDescriptor) throws -> DurableUndoDescriptor {
        switch descriptor {
        case .rename(let bookmark, let parentIdentity, let targetName, let expectedIdentity):
            return try applyRename(
                bookmark,
                parentIdentity: parentIdentity,
                targetName: targetName,
                expectedIdentity: expectedIdentity
            )
        case .move:
            return try applyMove(descriptor)
        case .copyCreated:
            return try applyCopyCreated(descriptor)
        case .restoreBinnedCopy:
            return try applyRestoreBinnedCopy(descriptor)
        case .restoreBinnedItem(
            let binItem, let parent, let parentIdentity, let name, let expectedIdentity
        ):
            return try applyRestoreBinnedItem(
                binItem,
                originalParent: parent,
                originalParentIdentity: parentIdentity,
                originalName: name,
                expectedIdentity: expectedIdentity
            )
        case .trashItem(let item, let parentIdentity, let expectedIdentity):
            return try applyTrashItem(
                item,
                parentIdentity: parentIdentity,
                expectedIdentity: expectedIdentity
            )
        case .createdItem(let output, let parent, let parentIdentity, let name, let snapshot):
            return try applyCreatedItem(
                output,
                parent: parent,
                parentIdentity: parentIdentity,
                outputName: name,
                expectedSnapshot: snapshot
            )
        case .restoreCreatedItemFromBin(let bin, let parent, let parentIdentity, let name, let identity):
            return try applyRestoreCreatedItemFromBin(
                bin,
                parent: parent,
                parentIdentity: parentIdentity,
                outputName: name,
                expectedIdentity: identity
            )
        case .grouped(let descriptors):
            return try applyGrouped(descriptors)
        }
    }

    private static func applyRename(
        _ bookmark: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        targetName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let access = try bookmark.resolve()
        guard expectedIdentity.matches(access.url) else { throw DurableOperationError.itemChanged }
        guard parentIdentity.matchesStableContainer(access.url.deletingLastPathComponent()) else {
            throw DurableOperationError.destinationChanged
        }
        let previousName = access.url.lastPathComponent
        let renamed = try FileOperations().rename(access.url, to: targetName)
        guard let identity = FileOperations.identity(of: renamed),
              let newBookmark = try? FileAccessBookmark.capture(renamed) else {
            throw DurableOperationError.accessUnavailable
        }
        return .rename(
            item: newBookmark,
            parentIdentity: parentIdentity,
            targetName: previousName,
            expectedIdentity: PersistedFileIdentity(identity)
        )
    }

    private static func applyMove(_ descriptor: DurableUndoDescriptor) throws -> DurableUndoDescriptor {
        guard case .move(
            let itemBookmark,
            let itemParentIdentity,
            let targetParent,
            let targetParentIdentity,
            let targetName,
            let expectedIdentity
        ) = descriptor else {
            throw DurableOperationError.unsupportedOperation
        }

        let itemAccess = try itemBookmark.resolve()
        let parentAccess = try targetParent.resolve()
        guard expectedIdentity.matches(itemAccess.url) else { throw DurableOperationError.itemChanged }
        if let itemParentIdentity,
           !itemParentIdentity.matchesStableContainer(itemAccess.url.deletingLastPathComponent()) {
            throw DurableOperationError.destinationChanged
        }
        guard targetParentIdentity.matchesStableContainer(parentAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let oldParent = itemAccess.url.deletingLastPathComponent()
        guard let oldParentIdentity = FileOperations.identity(of: oldParent) else {
            throw DurableOperationError.accessUnavailable
        }
        let oldParentBookmark = try FileAccessBookmark.capture(oldParent)
        let oldName = itemAccess.url.lastPathComponent
        let destination = parentAccess.url.appendingPathComponent(targetName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations.moveWithoutReplacing(itemAccess.url, to: destination)
        guard let newIdentity = FileOperations.identity(of: destination),
              let newBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .move(
            item: newBookmark,
            itemParentIdentity: PersistedFileIdentity(targetParentIdentity),
            targetParent: oldParentBookmark,
            targetParentIdentity: PersistedFileIdentity(oldParentIdentity),
            targetName: oldName,
            expectedIdentity: PersistedFileIdentity(newIdentity)
        )
    }

    private static func applyCopyCreated(_ descriptor: DurableUndoDescriptor) throws -> DurableUndoDescriptor {
        guard case .copyCreated(
            let outputBookmark,
            let source,
            let sourceIdentity,
            let destinationFolder,
            let destinationFolderIdentity,
            let outputName,
            let expectedSnapshot
        ) = descriptor else {
            throw DurableOperationError.unsupportedOperation
        }

        let outputAccess = try outputBookmark.resolve()
        let sourceAccess = try source.resolve()
        let folderAccess = try destinationFolder.resolve()
        guard expectedSnapshot.matches(outputAccess.url) else { throw DurableOperationError.itemChanged }
        guard sourceIdentity.matches(sourceAccess.url) else { throw DurableOperationError.sourceChanged }
        guard destinationFolderIdentity.matchesStableContainer(folderAccess.url),
              destinationFolderIdentity.matchesStableContainer(outputAccess.url.deletingLastPathComponent()) else {
            throw DurableOperationError.destinationChanged
        }
        guard let binURL = try FileOperations().trash(outputAccess.url),
              let binBookmark = try? FileAccessBookmark.capture(binURL),
              let binIdentity = FileOperations.identity(of: binURL) else {
            throw DurableOperationError.accessUnavailable
        }
        return .restoreBinnedCopy(
            binItem: binBookmark,
            source: source,
            sourceIdentity: sourceIdentity,
            destinationFolder: destinationFolder,
            destinationFolderIdentity: destinationFolderIdentity,
            outputName: outputName,
            expectedIdentity: PersistedFileIdentity(binIdentity)
        )
    }

    private static func applyRestoreBinnedCopy(_ descriptor: DurableUndoDescriptor) throws -> DurableUndoDescriptor {
        guard case .restoreBinnedCopy(
            let binBookmark,
            let source,
            let sourceIdentity,
            let destinationFolder,
            let destinationFolderIdentity,
            let outputName,
            let expectedIdentity
        ) = descriptor else {
            throw DurableOperationError.unsupportedOperation
        }

        let binAccess = try binBookmark.resolve()
        let sourceAccess = try source.resolve()
        let folderAccess = try destinationFolder.resolve()
        guard expectedIdentity.matches(binAccess.url) else { throw DurableOperationError.itemChanged }
        guard sourceIdentity.matches(sourceAccess.url) else { throw DurableOperationError.sourceChanged }
        guard destinationFolderIdentity.matchesStableContainer(folderAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let destination = folderAccess.url.appendingPathComponent(outputName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations().restoreFromBin(binAccess.url, to: destination)
        guard let snapshot = FileOperations.operationSnapshot(of: destination),
              let outputBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .copyCreated(
            output: outputBookmark,
            source: source,
            sourceIdentity: sourceIdentity,
            destinationFolder: destinationFolder,
            destinationFolderIdentity: destinationFolderIdentity,
            outputName: outputName,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }

    private static func applyRestoreBinnedItem(
        _ binBookmark: FileAccessBookmark,
        originalParent: FileAccessBookmark,
        originalParentIdentity: PersistedFileIdentity,
        originalName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let binAccess = try binBookmark.resolve()
        let parentAccess = try originalParent.resolve()
        guard expectedIdentity.matches(binAccess.url) else { throw DurableOperationError.itemChanged }
        guard originalParentIdentity.matchesStableContainer(parentAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let destination = parentAccess.url.appendingPathComponent(originalName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations().restoreFromBin(binAccess.url, to: destination)
        guard let restoredIdentity = FileOperations.identity(of: destination),
              let restoredBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .trashItem(
            item: restoredBookmark,
            parentIdentity: originalParentIdentity,
            expectedIdentity: PersistedFileIdentity(restoredIdentity)
        )
    }

    private static func applyCreatedItem(
        _ outputBookmark: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedSnapshot: PersistedFileOperationSnapshot
    ) throws -> DurableUndoDescriptor {
        let outputAccess = try outputBookmark.resolve()
        let parentAccess = try parent.resolve()
        guard expectedSnapshot.matches(outputAccess.url) else { throw DurableOperationError.itemChanged }
        guard parentIdentity.matchesStableContainer(parentAccess.url),
              parentIdentity.matchesStableContainer(outputAccess.url.deletingLastPathComponent()) else {
            throw DurableOperationError.destinationChanged
        }
        guard let binURL = try FileOperations().trash(outputAccess.url),
              let binIdentity = FileOperations.identity(of: binURL),
              let binBookmark = try? FileAccessBookmark.capture(binURL) else {
            throw DurableOperationError.accessUnavailable
        }
        return .restoreCreatedItemFromBin(
            binItem: binBookmark,
            parent: parent,
            parentIdentity: parentIdentity,
            outputName: outputName,
            expectedIdentity: PersistedFileIdentity(binIdentity)
        )
    }

    private static func applyRestoreCreatedItemFromBin(
        _ binBookmark: FileAccessBookmark,
        parent: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        outputName: String,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let binAccess = try binBookmark.resolve()
        let parentAccess = try parent.resolve()
        guard expectedIdentity.matches(binAccess.url) else { throw DurableOperationError.itemChanged }
        guard parentIdentity.matchesStableContainer(parentAccess.url) else {
            throw DurableOperationError.destinationChanged
        }
        let destination = parentAccess.url.appendingPathComponent(outputName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw DurableOperationError.destinationOccupied
        }
        try FileOperations().restoreFromBin(binAccess.url, to: destination)
        guard let snapshot = FileOperations.operationSnapshot(of: destination),
              let outputBookmark = try? FileAccessBookmark.capture(destination) else {
            throw DurableOperationError.accessUnavailable
        }
        return .createdItem(
            output: outputBookmark,
            parent: parent,
            parentIdentity: parentIdentity,
            outputName: outputName,
            expectedSnapshot: PersistedFileOperationSnapshot(snapshot)
        )
    }

    private static func applyTrashItem(
        _ itemBookmark: FileAccessBookmark,
        parentIdentity: PersistedFileIdentity,
        expectedIdentity: PersistedFileIdentity
    ) throws -> DurableUndoDescriptor {
        let itemAccess = try itemBookmark.resolve()
        guard expectedIdentity.matches(itemAccess.url) else { throw DurableOperationError.itemChanged }
        let parentURL = itemAccess.url.deletingLastPathComponent()
        guard parentIdentity.matchesStableContainer(parentURL) else { throw DurableOperationError.destinationChanged }
        guard let binURL = try FileOperations().trash(itemAccess.url),
              let binIdentity = FileOperations.identity(of: binURL),
              let binBookmark = try? FileAccessBookmark.capture(binURL),
              let parentBookmark = try? FileAccessBookmark.capture(parentURL) else {
            throw DurableOperationError.accessUnavailable
        }
        return .restoreBinnedItem(
            binItem: binBookmark,
            originalParent: parentBookmark,
            originalParentIdentity: parentIdentity,
            originalName: itemAccess.url.lastPathComponent,
            expectedIdentity: PersistedFileIdentity(binIdentity)
        )
    }

    private static func applyGrouped(_ descriptors: [DurableUndoDescriptor]) throws -> DurableUndoDescriptor {
        var inverses: [DurableUndoDescriptor] = []
        do {
            for descriptor in descriptors {
                inverses.append(try apply(descriptor))
            }
        } catch {
            for inverse in inverses.reversed() {
                _ = try? apply(inverse)
            }
            throw error
        }
        return .grouped(Array(inverses.reversed()))
    }
}
