import AppKit
import SwiftUI

private struct ConflictTransferWorkItem: Sendable {
    let source: URL
    let destinationFolder: URL
    let resolution: FileConflictResolution
    let conflict: FileConflict?
}

private func makeConflictTransferWorkItems(
    sources: [URL],
    into folder: URL,
    isCopy: Bool,
    resolutions: [String: FileConflictResolution],
    conflicts: [String: FileConflict]
) throws -> [ConflictTransferWorkItem] {
    var workItems: [ConflictTransferWorkItem] = []
    for source in sources {
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        let resolution = resolutions[destination.standardizedFileURL.path] ?? .keepBoth
        switch resolution {
        case .skip:
            continue
        case .mergeDirectories:
            guard isCopy,
                  FileConflictPlanner.isMergeableDirectory(source),
                  FileConflictPlanner.isMergeableDirectory(destination) else {
                throw FileOperationError.failed("Only ordinary folders can be merged during a copy.")
            }
            try appendMergedFolderContents(source, into: destination, workItems: &workItems)
        case .keepBoth, .replace:
            workItems.append(
                ConflictTransferWorkItem(
                    source: source,
                    destinationFolder: folder,
                    resolution: resolution,
                    conflict: conflicts[destination.standardizedFileURL.path]
                )
            )
        }
    }
    return workItems
}

private func appendMergedFolderContents(
    _ sourceFolder: URL,
    into destinationFolder: URL,
    workItems: inout [ConflictTransferWorkItem]
) throws {
    let children = try FileManager.default.contentsOfDirectory(
        at: sourceFolder,
        includingPropertiesForKeys: nil,
        options: []
    )
    for child in children {
        let destination = destinationFolder.appendingPathComponent(child.lastPathComponent)
        if FileConflictPlanner.isMergeableDirectory(child),
           FileConflictPlanner.isMergeableDirectory(destination) {
            try appendMergedFolderContents(child, into: destination, workItems: &workItems)
        } else {
            workItems.append(
                ConflictTransferWorkItem(
                    source: child,
                    destinationFolder: destinationFolder,
                    resolution: .keepBoth,
                    conflict: nil
                )
            )
        }
    }
}

struct TransferReviewRequest {
    let sources: [URL]
    let folder: URL
    let tab: TabModel
    let isCopy: Bool
    let alreadyInDestination: [URL]
    let onSuccess: (([URL]) -> Void)?
}

struct TransferExecutionRequest {
    let sources: [URL]
    let folder: URL
    let tab: TabModel
    let isCopy: Bool
    let alreadyInDestination: [URL]
    let resolutions: [String: FileConflictResolution]
    let conflicts: [String: FileConflict]
    let onSuccess: (([URL]) -> Void)?
}

private struct ReviewedCopyContext {
    let item: ConflictTransferWorkItem
    let durableItem: DurableCopyItem?
    let durableJob: DurableCopyJob?
    let tabID: UUID
    let folder: URL
}

private struct PreparedConflictTransferBatch {
    let workItems: [ConflictTransferWorkItem]
    let durableCopyJob: DurableCopyJob?
    let durableCopyItemsByPath: [String: DurableCopyItem]
    let itemByPath: [String: ConflictTransferWorkItem]
    let bytesTotal: Int64
}

@MainActor
extension MainView {
    func beginTransferReview(_ request: TransferReviewRequest) {
        Task {
            do {
                let plan = try await Task.detached(priority: .userInitiated) {
                    try FileConflictPlanner.plan(sources: request.sources, into: request.folder)
                }.value
                guard !plan.decisions.isEmpty else {
                    await performResolvedTransfer(TransferExecutionRequest(
                        sources: request.sources,
                        folder: request.folder,
                        tab: request.tab,
                        isCopy: request.isCopy,
                        alreadyInDestination: request.alreadyInDestination,
                        resolutions: [:],
                        conflicts: [:],
                        onSuccess: request.onSuccess
                    ))
                    return
                }
                pendingConflictSources = request.sources
                pendingConflictFolder = request.folder
                pendingConflictTabID = request.tab.id
                pendingConflictIsCopy = request.isCopy
                pendingConflictAlreadyThere = request.alreadyInDestination
                pendingConflictOnSuccess = request.onSuccess
                conflictReviewPlan = plan
                isConflictReviewPresented = true
            } catch {
                showError(error)
            }
        }
    }

    func performResolvedTransfer(_ request: TransferExecutionRequest) async {
        let workItems: [ConflictTransferWorkItem]
        do {
            workItems = try await Task.detached(priority: .userInitiated) {
                try makeConflictTransferWorkItems(
                    sources: request.sources,
                    into: request.folder,
                    isCopy: request.isCopy,
                    resolutions: request.resolutions,
                    conflicts: request.conflicts
                )
            }.value
        } catch {
            showError(error)
            return
        }
        guard !workItems.isEmpty else {
            if !request.isCopy { request.onSuccess?(request.alreadyInDestination) }
            return
        }

        let prepared = await prepareConflictTransferBatch(workItems, isCopy: request.isCopy)
        var completedMoves: [URL] = []
        let result = await fileOperationCenter.runBatchWithByteProgress(
            title: request.isCopy
                ? "Copying items to \(request.folder.lastPathComponent)"
                : "Moving items",
            items: prepared.workItems.map(\.source),
            bytesTotal: prepared.bytesTotal,
            retryFailedItems: false
        ) { url, reportBytes in
            guard let item = prepared.itemByPath[url.standardizedFileURL.path] else {
                throw FileOperationError.failed("The transfer queue lost its planned item.")
            }
            if request.isCopy {
                try await performReviewedCopy(
                    ReviewedCopyContext(
                        item: item,
                        durableItem: prepared.durableCopyItemsByPath[url.standardizedFileURL.path],
                        durableJob: prepared.durableCopyJob,
                        tabID: request.tab.id,
                        folder: request.folder
                    ),
                    reportBytes: reportBytes
                )
            } else {
                let undo = try await transferOneItem(
                    item.source,
                    into: item.destinationFolder,
                    resolution: item.resolution,
                    conflict: item.conflict,
                    onBytesCopied: reportBytes
                )
                await registerUndoBatch([undo], action: "Move")
                completedMoves.append(item.source)
                await finishTransfer([item.source], into: request.folder, in: request.tab, onSuccess: nil)
                request.onSuccess?(completedMoves + request.alreadyInDestination)
            }
        }
        if let message = result.errorMessage { showErrorMessage(message) }
    }

    private func prepareConflictTransferBatch(
        _ workItems: [ConflictTransferWorkItem],
        isCopy: Bool
    ) async -> PreparedConflictTransferBatch {
        var durableCopyJob: DurableCopyJob?
        if isCopy && workItems.allSatisfy({ $0.resolution == .keepBoth }) {
            durableCopyJob = try? await DurableOperationStore.shared.createCopyJob(
                items: workItems.map { (source: $0.source, destinationFolder: $0.destinationFolder) }
            )
        }
        var durableItemsByPath: [String: DurableCopyItem] = [:]
        if let durableCopyJob {
            for (workItem, durableItem) in zip(workItems, durableCopyJob.items) {
                durableItemsByPath[workItem.source.standardizedFileURL.path] = durableItem
            }
        }
        let estimates = await FileTransferEstimator.estimateBytes(for: workItems.map(\.source))
        let bytesTotal = workItems.reduce(Int64(0)) { total, item in
            let shouldCountBytes = isCopy
                || ((try? FileOperations.isSameVolume(item.source, item.destinationFolder)) == false)
            guard shouldCountBytes else { return total }
            let estimate = estimates[item.source] ?? 0
            return total > Int64.max - estimate ? Int64.max : total + estimate
        }
        let itemByPath = Dictionary(
            uniqueKeysWithValues: workItems.map { ($0.source.standardizedFileURL.path, $0) }
        )
        return PreparedConflictTransferBatch(
            workItems: workItems,
            durableCopyJob: durableCopyJob,
            durableCopyItemsByPath: durableItemsByPath,
            itemByPath: itemByPath,
            bytesTotal: bytesTotal
        )
    }

    private func performReviewedCopy(
        _ context: ReviewedCopyContext,
        reportBytes: @escaping @Sendable (Int64) -> Void
    ) async throws {
        do {
            try await markDurableCopyStartedIfNeeded(
                context.durableItem,
                job: context.durableJob,
                source: context.item.source,
                destination: context.item.destinationFolder
            )
            let output = try await copyReviewedTransfer(context.item, reportBytes: reportBytes)
            try await registerAndCompleteDurableCopy(
                output: output,
                item: context.durableItem,
                job: context.durableJob,
                source: context.item.source,
                destination: context.item.destinationFolder
            )
            recordActivity(.copy, output.0.lastPathComponent, at: context.folder)
            postFolderContentsChanged(context.item.destinationFolder)
            await refreshTab(id: context.tabID)
        } catch {
            if let item = context.durableItem, let job = context.durableJob {
                try? await DurableOperationStore.shared.markItemNeedsReview(
                    jobID: job.id,
                    itemID: item.id
                )
            }
            throw error
        }
    }

    private func markDurableCopyStartedIfNeeded(
        _ durableItem: DurableCopyItem?,
        job: DurableCopyJob?,
        source: URL,
        destination: URL
    ) async throws {
        guard let durableItem, let job else { return }
        let identitiesMatch = await Task.detached(priority: .utility) {
            durableItem.sourceIdentity.matches(source)
                && durableItem.destinationFolderIdentity.matches(destination)
        }.value
        guard identitiesMatch else {
            try? await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id, itemID: durableItem.id
            )
            throw DurableOperationError.sourceChanged
        }
        try await DurableOperationStore.shared.markItemInProgress(jobID: job.id, itemID: durableItem.id)
    }

    private func copyReviewedTransfer(
        _ item: ConflictTransferWorkItem,
        reportBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> (URL, UndoableOperation) {
        try await Task.detached {
            if item.resolution == .replace {
                guard let conflict = item.conflict,
                      let sourceIdentity = conflict.sourceIdentity,
                      let destinationIdentity = conflict.destinationIdentity,
                      let sourceSnapshot = conflict.sourceSnapshot,
                      let destinationSnapshot = conflict.destinationSnapshot else {
                    throw FileOperationError.failed("The reviewed replacement no longer has valid identity data.")
                }
                return try FileOperations().transferReplacingUndoable(
                    item.source,
                    into: item.destinationFolder,
                    copy: true,
                    preconditions: FileReplacementPreconditions(
                        sourceIdentity: sourceIdentity,
                        destinationIdentity: destinationIdentity,
                        sourceSnapshot: sourceSnapshot,
                        destinationSnapshot: destinationSnapshot
                    ),
                    onBytesCopied: reportBytes
                )
            }
            return try FileOperations().transferUndoable(
                item.source,
                into: item.destinationFolder,
                copy: true,
                onBytesCopied: reportBytes
            )
        }.value
    }

    private func registerAndCompleteDurableCopy(
        output: (URL, UndoableOperation),
        item: DurableCopyItem?,
        job: DurableCopyJob?,
        source: URL,
        destination: URL
    ) async throws {
        let journalID = UUID()
        let operation = output.1.withDurableJournalID(journalID)
        let wasPersisted = await FileUndoCoordinator.shared.registerDurably(operation, with: undoManager)
        guard item == nil || wasPersisted else { throw DurableOperationError.unsupportedOperation }
        guard let item, let job else { return }
        let identitiesMatch = await Task.detached(priority: .utility) {
            item.sourceIdentity.matches(source)
                && item.destinationFolderIdentity.matches(destination)
        }.value
        guard identitiesMatch else { throw DurableOperationError.sourceChanged }
        try await DurableOperationStore.shared.markItemCompleted(
            jobID: job.id,
            itemID: item.id,
            outputURL: output.0
        )
    }

    private func transferOneItem(
        _ url: URL,
        into folder: URL,
        resolution: FileConflictResolution = .keepBoth,
        conflict: FileConflict? = nil,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) async throws -> UndoableOperation {
        let sourceCommentsURL = try await commentsStoreURLForFolderMove(url)
        let replacedDestination = folder.appendingPathComponent(url.lastPathComponent)
        let colorRoots = resolution == .replace ? [url, replacedDestination] : []
        let previousColors = resolution == .replace
            ? FolderColorStore.shared.snapshotSubtrees(at: colorRoots)
            : nil
        let (destination, fileUndo) = try await Task.detached {
            if resolution == .replace {
                guard let conflict,
                      let sourceIdentity = conflict.sourceIdentity,
                      let destinationIdentity = conflict.destinationIdentity,
                      let sourceSnapshot = conflict.sourceSnapshot,
                      let destinationSnapshot = conflict.destinationSnapshot else {
                    throw FileOperationError.failed("The reviewed replacement no longer has valid identity data.")
                }
                return try FileOperations().transferReplacingUndoable(
                    url,
                    into: folder,
                    copy: false,
                    preconditions: FileReplacementPreconditions(
                        sourceIdentity: sourceIdentity,
                        destinationIdentity: destinationIdentity,
                        sourceSnapshot: sourceSnapshot,
                        destinationSnapshot: destinationSnapshot
                    ),
                    onBytesCopied: onBytesCopied
                )
            }
            return try FileOperations().transferUndoable(
                url, into: folder, copy: false, onBytesCopied: onBytesCopied
            )
        }.value
        let fileAndCommentsUndo = try await folderMoveUndo(
            fileUndo,
            sourceCommentsURL: sourceCommentsURL,
            destination: destination
        )
        let colorMoves = [FolderColorPathMove(source: url, destination: destination)]
        FolderColorStore.shared.remapSubtrees(colorMoves)
        let colorUndo: UndoableOperation
        if let previousColors {
            colorUndo = FolderColorStore.shared.subtreeRestorationUndoCommand(
                at: colorRoots, restoring: previousColors
            )
        } else {
            colorUndo = FolderColorStore.shared.remapUndoCommand(moves: colorMoves)
        }
        return UndoableOperation.grouped(
            label: fileAndCommentsUndo.label,
            operations: [fileAndCommentsUndo, colorUndo]
        )
    }
}
