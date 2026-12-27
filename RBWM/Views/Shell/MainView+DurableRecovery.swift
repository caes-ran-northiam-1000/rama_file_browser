import AppKit
import Foundation
import SwiftUI

private struct PreparedDurableCopyItem: Sendable {
    let item: DurableCopyItem
    let source: ResolvedFileAccess
    let destination: ResolvedFileAccess
}

private struct DurableCopyReviewItem: Sendable {
    let itemID: UUID
    let reason: DurableCopyReviewReason
}

private struct DurableCopyPreparation: Sendable {
    let validItems: [PreparedDurableCopyItem]
    let reviewItems: [DurableCopyReviewItem]
}

@MainActor
extension MainView {
    func loadDurableOperationRecovery(showPrompt: Bool) async {
        do {
            let jobs = try await DurableOperationStore.shared.recoverableCopyJobs()
            let undoEntries = try await DurableOperationStore.shared.allUndoEntries()
            durableRecoveryJobs = jobs
            durableUndoEntries = undoEntries
            guard showPrompt, !jobs.isEmpty || !undoEntries.isEmpty else { return }
            if await DurableOperationStore.shared.claimRecoveryPresentation() {
                isDurableRecoveryPresented = true
            }
        } catch {
            showErrorMessage(String(localized: "Saved operation recovery data could not be loaded: \(error.localizedDescription)"))
        }
    }

    func closeDurableRecovery() {
        isDurableRecoveryPresented = false
    }

    func dismissDurableCopyJob(_ id: UUID) {
        Task {
            do {
                try await DurableOperationStore.shared.dismissCopyJob(id)
                await loadDurableOperationRecovery(showPrompt: false)
            } catch {
                showErrorMessage(error.localizedDescription)
            }
        }
    }

    func resumeDurableCopyJob(_ job: DurableCopyJob) {
        isDurableRecoveryPresented = false
        Task {
            await performDurableCopyResume(job)
        }
    }

    private func performDurableCopyResume(_ job: DurableCopyJob) async {
        let pendingItems = job.items.filter { $0.state == .pending }
        guard !pendingItems.isEmpty else {
            await loadDurableOperationRecovery(showPrompt: false)
            return
        }

        let preparation = await prepareDurableCopyItems(pendingItems)
        for reviewItem in preparation.reviewItems {
            try? await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: reviewItem.itemID,
                reason: reviewItem.reason
            )
        }
        guard !preparation.validItems.isEmpty else {
            let reason = preparation.reviewItems.first?.reason.explanation
                ?? String(localized: "No pending copy items remain safe to resume.")
            showErrorMessage(reason)
            await loadDurableOperationRecovery(showPrompt: false)
            return
        }

        let result = await runDurableCopyBatch(job, items: preparation.validItems)
        if let message = result.errorMessage {
            showErrorMessage(message)
        }
        await loadDurableOperationRecovery(showPrompt: false)
        if !durableRecoveryJobs.isEmpty || !durableUndoEntries.isEmpty {
            isDurableRecoveryPresented = true
        }
    }

    private func prepareDurableCopyItems(_ items: [DurableCopyItem]) async -> DurableCopyPreparation {
        await Task.detached(priority: .userInitiated) {
            var validItems: [PreparedDurableCopyItem] = []
            var reviewItems: [DurableCopyReviewItem] = []
            for item in items {
                do {
                    let source = try item.sourceBookmark.resolve()
                    let destination = try item.destinationFolderBookmark.resolve()
                    guard item.sourceIdentity.matches(source.url),
                          item.sourceSnapshot?.matches(source.url) == true else {
                        throw DurableOperationError.sourceChanged
                    }
                    guard item.destinationFolderIdentity.matchesStableContainer(destination.url) else {
                        throw DurableOperationError.destinationChanged
                    }
                    validItems.append(PreparedDurableCopyItem(
                        item: item,
                        source: source,
                        destination: destination
                    ))
                } catch {
                    reviewItems.append(DurableCopyReviewItem(
                        itemID: item.id,
                        reason: DurableCopyReviewReason.classify(error)
                    ))
                }
            }
            return DurableCopyPreparation(validItems: validItems, reviewItems: reviewItems)
        }.value
    }

    private func runDurableCopyBatch(
        _ job: DurableCopyJob,
        items: [PreparedDurableCopyItem]
    ) async -> FileOperationProgress {
        let urls = items.map { $0.source.url }
        let estimates = await FileTransferEstimator.estimateBytes(for: urls)
        let bytesTotal = estimates.values.reduce(Int64(0)) { total, value in
            total > Int64.max - value ? Int64.max : total + value
        }
        let byPath = Dictionary(
            uniqueKeysWithValues: items.map { ($0.source.url.standardizedFileURL.path, $0) }
        )
        return await fileOperationCenter.runBatchWithByteProgress(
            title: "Resuming interrupted copy",
            items: urls,
            bytesTotal: bytesTotal,
            retryFailedItems: false
        ) { url, reportBytes in
            guard let preparedItem = byPath[url.standardizedFileURL.path] else {
                throw DurableOperationError.unsupportedOperation
            }
            try await self.performDurableCopyItem(preparedItem, job: job, reportBytes: reportBytes)
        }
    }

    private func performDurableCopyItem(
        _ preparedItem: PreparedDurableCopyItem,
        job: DurableCopyJob,
        reportBytes: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let item = preparedItem.item
        do {
            try await validateDurableCopyItem(preparedItem)
            try await DurableOperationStore.shared.markItemInProgress(jobID: job.id, itemID: item.id)
            let (outputURL, undoOperation) = try await copyDurableItem(
                preparedItem,
                reportBytes: reportBytes
            )
            let wasPersisted = await persistRecoveredCopyUndo(undoOperation)
            guard wasPersisted else { throw DurableOperationError.unsupportedOperation }
            try await revalidateDurableCopyItem(preparedItem)
            try await DurableOperationStore.shared.markItemCompleted(
                jobID: job.id,
                itemID: item.id,
                outputURL: outputURL
            )
            postFolderContentsChanged(preparedItem.destination.url)
        } catch {
            try? await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: item.id,
                reason: DurableCopyReviewReason.classify(error)
            )
            throw error
        }
    }

    private func validateDurableCopyItem(_ preparedItem: PreparedDurableCopyItem) async throws {
        let sourceMatches = await Task.detached(priority: .utility) {
            preparedItem.item.sourceIdentity.matches(preparedItem.source.url)
                && preparedItem.item.sourceSnapshot?.matches(preparedItem.source.url) == true
        }.value
        guard sourceMatches else { throw DurableOperationError.sourceChanged }
        let destinationMatches = await Task.detached(priority: .utility) {
            preparedItem.item.destinationFolderIdentity.matchesStableContainer(preparedItem.destination.url)
        }.value
        guard destinationMatches else { throw DurableOperationError.destinationChanged }
    }

    private func revalidateDurableCopyItem(_ preparedItem: PreparedDurableCopyItem) async throws {
        try await validateDurableCopyItem(preparedItem)
    }

    private func copyDurableItem(
        _ preparedItem: PreparedDurableCopyItem,
        reportBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> (URL, UndoableOperation) {
        try await Task.detached(priority: .userInitiated) {
            try FileOperations().transferUndoable(
                preparedItem.source.url,
                into: preparedItem.destination.url,
                copy: true,
                onBytesCopied: reportBytes
            )
        }.value
    }

    private func persistRecoveredCopyUndo(_ operation: UndoableOperation) async -> Bool {
        let id = UUID()
        return await FileUndoCoordinator.shared.registerDurably(
            operation.withDurableJournalID(id),
            with: FileUndoCoordinator.shared.applicationUndoManager
        )
    }

    func revealDurableCopySource(_ item: DurableCopyItem) {
        revealDurableBookmark(item.sourceBookmark)
    }

    func revealDurableCopyDestination(_ item: DurableCopyItem) {
        revealDurableBookmark(item.destinationFolderBookmark)
    }

    private func revealDurableBookmark(_ bookmark: FileAccessBookmark) {
        do {
            let access = try bookmark.resolve()
            NSWorkspace.shared.activateFileViewerSelecting([access.url])
        } catch {
            showErrorMessage(error.localizedDescription)
        }
    }

    func dismissDurableUndoEntry(_ id: UUID) {
        Task {
            do {
                try await DurableOperationStore.shared.removeUndoEntry(id)
                await loadDurableOperationRecovery(showPrompt: false)
            } catch {
                showErrorMessage(error.localizedDescription)
            }
        }
    }

    func applyPersistentUndoEntry(_ entry: DurableUndoEntry) {
        Task {
            do {
                if let updatedEntry = try await DurableOperationStore.shared.applyPersistentUndo(entry.id) {
                    let operation = updatedEntry.descriptor
                        .makeUndoableOperation(label: updatedEntry.label)
                        .withDurableJournalID(updatedEntry.id)
                    await FileUndoCoordinator.shared.registerDurably(
                        operation,
                        with: FileUndoCoordinator.shared.applicationUndoManager,
                        durableDirection: updatedEntry.direction
                    )
                }
                await loadDurableOperationRecovery(showPrompt: false)
            } catch {
                showErrorMessage(String(localized: "The saved \(entry.direction == .undo ? "undo" : "redo") could not be applied: \(error.localizedDescription)"))
                await loadDurableOperationRecovery(showPrompt: false)
            }
        }
    }
}
