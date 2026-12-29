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

@MainActor
private final class TransferCompletionState {
    var completedMoves: [URL] = []
}

private struct PreparedTransferExecution {
    let request: TransferExecutionRequest
    let batch: PreparedConflictTransferBatch
    let completion: TransferCompletionState
}

private struct FolderColorUndoState {
    let roots: [URL]
    let previousColors: [String: FolderColor]?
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
    let recoveryWarning: String?
}

@MainActor
extension MainView {
    func beginTransferReview(_ request: TransferReviewRequest) {
        Task {
            do {
                let sources = request.sources
                let destinationFolder = request.folder
                let plan = try await Task.detached(priority: .userInitiated) {
                    try FileConflictPlanner.plan(sources: sources, into: destinationFolder)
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
            let sources = request.sources
            let destinationFolder = request.folder
            let isCopy = request.isCopy
            let resolutions = request.resolutions
            let conflicts = request.conflicts
            workItems = try await Task.detached(priority: .userInitiated) {
                try makeConflictTransferWorkItems(
                    sources: sources,
                    into: destinationFolder,
                    isCopy: isCopy,
                    resolutions: resolutions,
                    conflicts: conflicts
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

        let batch = await prepareConflictTransferBatch(workItems, isCopy: request.isCopy)
        if let warning = batch.recoveryWarning {
            showErrorMessage(warning)
        }
        let context = PreparedTransferExecution(
            request: request,
            batch: batch,
            completion: TransferCompletionState()
        )
        let result = await runPreparedTransfer(context)
        if let message = result.errorMessage { showErrorMessage(message) }
    }

    private func runPreparedTransfer(_ context: PreparedTransferExecution) async -> FileOperationProgress {
        await fileOperationCenter.runBatchWithByteProgress(
            title: context.request.isCopy
                ? "Copying items to \(context.request.folder.lastPathComponent)"
                : "Moving items",
            items: context.batch.workItems.map(\.source),
            bytesTotal: context.batch.bytesTotal,
            retryFailedItems: false
        ) { url, reportBytes in
            try await self.performPreparedTransferItem(
                url,
                context: context,
                reportBytes: reportBytes
            )
        }
    }

    private func performPreparedTransferItem(
        _ url: URL,
        context: PreparedTransferExecution,
        reportBytes: @escaping @Sendable (Int64) -> Void
    ) async throws {
        guard let item = context.batch.itemByPath[url.standardizedFileURL.path] else {
            throw FileOperationError.failed("The transfer queue lost its planned item.")
        }
        if context.request.isCopy {
            try await performReviewedCopy(
                ReviewedCopyContext(
                    item: item,
                    durableItem: context.batch.durableCopyItemsByPath[url.standardizedFileURL.path],
                    durableJob: context.batch.durableCopyJob,
                    tabID: context.request.tab.id,
                    folder: context.request.folder
                ),
                reportBytes: reportBytes
            )
            return
        }

        let undo = try await transferOneItem(
            item.source,
            into: item.destinationFolder,
            resolution: item.resolution,
            conflict: item.conflict,
            onBytesCopied: reportBytes
        )
        await registerUndoBatch([undo], action: "Move")
        context.completion.completedMoves.append(item.source)
        await finishTransfer(
            [item.source],
            into: context.request.folder,
            in: context.request.tab,
            onSuccess: nil
        )
        context.request.onSuccess?(
            context.completion.completedMoves + context.request.alreadyInDestination
        )
    }

    private func prepareConflictTransferBatch(
        _ workItems: [ConflictTransferWorkItem],
        isCopy: Bool
    ) async -> PreparedConflictTransferBatch {
        var durableCopyJob: DurableCopyJob?
        var recoveryWarning: String?
        if isCopy && workItems.allSatisfy({ $0.resolution == .keepBoth }) {
            do {
                durableCopyJob = try await DurableOperationStore.shared.createCopyJob(
                    items: workItems.map { (source: $0.source, destinationFolder: $0.destinationFolder) }
                )
            } catch {
                recoveryWarning = (
                    "This copy can continue, but restart recovery could not be saved. "
                    + "If the app stops during transfer, inspect the destination before copying again. "
                    + error.localizedDescription
                )
            }
        } else if isCopy {
            recoveryWarning = (
                "This copy includes replacement or folder-merge work and cannot currently be resumed after relaunch. "
                + "Inspect its destination manually if the app stops during transfer."
            )
        } else if workItems.contains(where: { (try? FileOperations.isSameVolume($0.source, $0.destinationFolder)) == false }) {
            recoveryWarning = (
                "This move crosses storage volumes. If the app stops during its copy-and-Bin sequence, "
                + "inspect both source and destination before retrying; interrupted moves are never replayed automatically."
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
            bytesTotal: bytesTotal,
            recoveryWarning: recoveryWarning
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
                    itemID: item.id,
                    reason: DurableCopyReviewReason.classify(error)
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
        let sourceMatches = await Task.detached(priority: .utility) {
            durableItem.sourceIdentity.matches(source)
                && durableItem.sourceSnapshot?.matches(source) == true
        }.value
        guard sourceMatches else {
            try? await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: durableItem.id,
                reason: .sourceChanged
            )
            throw DurableOperationError.sourceChanged
        }
        let destinationMatches = await Task.detached(priority: .utility) {
            durableItem.destinationFolderIdentity.matchesStableContainer(destination)
        }.value
        guard destinationMatches else {
            try? await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: durableItem.id,
                reason: .destinationChanged
            )
            throw DurableOperationError.destinationChanged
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
        let sourceMatches = await Task.detached(priority: .utility) {
            item.sourceIdentity.matches(source)
                && item.sourceSnapshot?.matches(source) == true
        }.value
        guard sourceMatches else {
            try await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: item.id,
                reason: .sourceChanged
            )
            throw DurableOperationError.sourceChanged
        }
        let destinationMatches = await Task.detached(priority: .utility) {
            item.destinationFolderIdentity.matchesStableContainer(destination)
        }.value
        guard destinationMatches else {
            try await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: item.id,
                reason: .destinationChanged
            )
            throw DurableOperationError.destinationChanged
        }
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
        let colorState = makeFolderColorUndoState(for: url, into: folder, resolution: resolution)
        let (destination, fileUndo) = try await executeFileTransfer(
            url,
            into: folder,
            resolution: resolution,
            conflict: conflict,
            onBytesCopied: onBytesCopied
        )
        let fileAndCommentsUndo = try await folderMoveUndo(
            fileUndo,
            sourceCommentsURL: sourceCommentsURL,
            destination: destination
        )
        return finishFolderMoveUndo(
            fileAndCommentsUndo,
            source: url,
            destination: destination,
            colorState: colorState
        )
    }

    private func makeFolderColorUndoState(
        for source: URL,
        into folder: URL,
        resolution: FileConflictResolution
    ) -> FolderColorUndoState {
        let replacedDestination = folder.appendingPathComponent(source.lastPathComponent)
        let roots = resolution == .replace ? [source, replacedDestination] : []
        let colors = resolution == .replace
            ? FolderColorStore.shared.snapshotSubtrees(at: roots)
            : nil
        return FolderColorUndoState(roots: roots, previousColors: colors)
    }

    private func executeFileTransfer(
        _ url: URL,
        into folder: URL,
        resolution: FileConflictResolution,
        conflict: FileConflict?,
        onBytesCopied: @escaping @Sendable (Int64) -> Void
    ) async throws -> (URL, UndoableOperation) {
        try await Task.detached {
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
                url,
                into: folder,
                copy: false,
                onBytesCopied: onBytesCopied
            )
        }.value
    }

    private func finishFolderMoveUndo(
        _ fileAndCommentsUndo: UndoableOperation,
        source: URL,
        destination: URL,
        colorState: FolderColorUndoState
    ) -> UndoableOperation {
        let moves = [FolderColorPathMove(source: source, destination: destination)]
        FolderColorStore.shared.remapSubtrees(moves)
        let colorUndo: UndoableOperation
        if let previousColors = colorState.previousColors {
            colorUndo = FolderColorStore.shared.subtreeRestorationUndoCommand(
                at: colorState.roots,
                restoring: previousColors
            )
        } else {
            colorUndo = FolderColorStore.shared.remapUndoCommand(moves: moves)
        }
        return UndoableOperation.grouped(
            label: fileAndCommentsUndo.label,
            operations: [fileAndCommentsUndo, colorUndo]
        )
    }
}
