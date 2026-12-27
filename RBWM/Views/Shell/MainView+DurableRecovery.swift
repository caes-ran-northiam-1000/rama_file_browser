import AppKit
import Foundation
import SwiftUI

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
            showErrorMessage("Saved operation recovery data could not be loaded: \(error.localizedDescription)")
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
        let resumableItems = job.items.filter { $0.state == .pending }
        guard !resumableItems.isEmpty else {
            await loadDurableOperationRecovery(showPrompt: false)
            return
        }

        let preparation = await Task.detached(priority: .userInitiated) {
            var valid: [(item: DurableCopyItem, source: ResolvedFileAccess, destination: ResolvedFileAccess)] = []
            var review: [(id: UUID, reason: String)] = []

            for item in resumableItems {
                do {
                    let source = try item.sourceBookmark.resolve()
                    let destination = try item.destinationFolderBookmark.resolve()
                    guard item.sourceIdentity.matches(source.url) else {
                        throw DurableOperationError.sourceChanged
                    }
                    guard item.destinationFolderIdentity.matches(destination.url) else {
                        throw DurableOperationError.destinationChanged
                    }
                    valid.append((item, source, destination))
                } catch {
                    review.append((item.id, error.localizedDescription))
                }
            }
            return (valid, review)
        }.value

        for item in preparation.review {
            try? await DurableOperationStore.shared.markItemNeedsReview(
                jobID: job.id,
                itemID: item.id
            )
        }

        let prepared = preparation.valid
        guard !prepared.isEmpty else {
            showErrorMessage(
                preparation.review.first?.reason
                    ?? "No pending copy items remain safe to resume."
            )
            await loadDurableOperationRecovery(showPrompt: false)
            return
        }

        let urls = prepared.map { $0.source.url }
        let estimates = await FileTransferEstimator.estimateBytes(for: urls)
        let bytesTotal = estimates.values.reduce(Int64(0)) { total, value in
            total > Int64.max - value ? Int64.max : total + value
        }
        let byPath = Dictionary(
            uniqueKeysWithValues: prepared.map { ($0.source.url.standardizedFileURL.path, $0) }
        )

        let result = await fileOperationCenter.runBatchWithByteProgress(
            title: "Resuming interrupted copy",
            items: urls,
            bytesTotal: bytesTotal,
            retryFailedItems: false
        ) { url, reportBytes in
            guard let item = byPath[url.standardizedFileURL.path] else {
                throw DurableOperationError.unsupportedOperation
            }
            let identitiesBeforeCopyMatch = await Task.detached(priority: .utility) {
                item.item.sourceIdentity.matches(item.source.url)
                    && item.item.destinationFolderIdentity.matches(item.destination.url)
            }.value
            guard identitiesBeforeCopyMatch else {
                try? await DurableOperationStore.shared.markItemNeedsReview(
                    jobID: job.id, itemID: item.item.id
                )
                throw DurableOperationError.sourceChanged
            }
            try await DurableOperationStore.shared.markItemInProgress(jobID: job.id, itemID: item.item.id)
            do {
                let (outputURL, undoOperation) = try await Task.detached(priority: .userInitiated) {
                    try FileOperations().transferUndoable(
                        item.source.url,
                        into: item.destination.url,
                        copy: true,
                        onBytesCopied: reportBytes
                    )
                }.value

                let undoID = UUID()
                let journaledUndo = undoOperation.withDurableJournalID(undoID)
                let undoWasPersisted = await FileUndoCoordinator.shared.registerDurably(
                    journaledUndo,
                    with: FileUndoCoordinator.shared.applicationUndoManager
                )
                guard undoWasPersisted else {
                    try? await DurableOperationStore.shared.markItemNeedsReview(
                        jobID: job.id,
                        itemID: item.item.id
                    )
                    throw DurableOperationError.unsupportedOperation
                }

                let identitiesAfterCopyMatch = await Task.detached(priority: .utility) {
                    item.item.sourceIdentity.matches(item.source.url)
                        && item.item.destinationFolderIdentity.matches(item.destination.url)
                }.value
                guard identitiesAfterCopyMatch else {
                    try? await DurableOperationStore.shared.markItemNeedsReview(
                        jobID: job.id,
                        itemID: item.item.id
                    )
                    throw DurableOperationError.sourceChanged
                }

                do {
                    try await DurableOperationStore.shared.markItemCompleted(
                        jobID: job.id,
                        itemID: item.item.id,
                        outputURL: outputURL
                    )
                } catch {
                    // Publication succeeded, but its durable completion checkpoint did not.
                    // The durable undo entry remains available; this item still requires review.
                    try? await DurableOperationStore.shared.markItemNeedsReview(
                        jobID: job.id,
                        itemID: item.item.id
                    )
                    throw error
                }
                postFolderContentsChanged(item.destination.url)
            } catch {
                try? await DurableOperationStore.shared.markItemNeedsReview(
                    jobID: job.id,
                    itemID: item.item.id
                )
                throw error
            }
        }

        if let message = result.errorMessage {
            showErrorMessage(message)
        }
        await loadDurableOperationRecovery(showPrompt: false)
        if !durableRecoveryJobs.isEmpty || !durableUndoEntries.isEmpty {
            isDurableRecoveryPresented = true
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
                showErrorMessage("The saved \(entry.direction == .undo ? "undo" : "redo") could not be applied: \(error.localizedDescription)")
                await loadDurableOperationRecovery(showPrompt: false)
            }
        }
    }
}
