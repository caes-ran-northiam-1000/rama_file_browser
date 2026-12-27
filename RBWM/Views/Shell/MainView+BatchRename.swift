import AppKit
import SwiftUI

private func makeBatchRenameUndoCommand(
    sources: [URL],
    destinations: [URL],
    parent: URL,
    commentsStore: CommentsStore
) -> UndoableOperation {
    let moves = zip(sources, destinations).map {
        FileRenameMove(source: $0.0, destination: $0.1)
    }
    let rollbackMoves = zip(destinations, sources).map {
        FileRenameMove(source: $0.0, destination: $0.1)
    }
    let commentsMapping = Dictionary(uniqueKeysWithValues: zip(sources, destinations).map {
        ($0.lastPathComponent, $1.lastPathComponent)
    })

    return UndoableOperation(label: "Batch Rename") {
        try FileOperations().renameItems(moves)
        do {
            try await commentsStore.renameItems(commentsMapping, in: parent)
        } catch {
            _ = try? FileOperations().renameItems(rollbackMoves)
            throw error
        }
        NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
        return makeBatchRenameUndoCommand(
            sources: destinations,
            destinations: sources,
            parent: parent,
            commentsStore: commentsStore
        )
    }
}

/// Batch renaming and its coordinated comments/undo transaction.
@MainActor
extension MainView {
    func beginBatchRename(in tab: TabModel) {
        let urls = selectedItems(in: tab).map(\.url)
        guard urls.count > 1 else { return }
        batchRenameURLs = urls
        batchRenameTabID = tab.id
        isBatchRenamePresented = true
    }

    func performBatchRename(_ urls: [URL], options: BatchRenameOptions, in tab: TabModel) {
        guard !urls.isEmpty else { return }
        guard let invalid = BatchRenameEngine.preview(urls, options: options).first(where: { !$0.isValid }) else {
            let parent = urls[0].deletingLastPathComponent()
            Task {
                do {
                    let renamedURLs = try await renameFilesAndComments(urls, options: options, parent: parent)
                    await registerBatchRenameUndo(originals: urls, renamed: renamedURLs, parent: parent)
                    recordActivity(.rename, "Batch renamed \(urls.count) items", at: parent)
                    postFolderContentsChanged(parent)
                    await refreshComments(for: parent)
                    await refreshTab(id: tab.id)
                } catch {
                    showError(error)
                }
            }
            return
        }
        showErrorMessage(invalid.issue ?? "Review the batch rename preview.")
    }

    private func renameFilesAndComments(
        _ originals: [URL],
        options: BatchRenameOptions,
        parent: URL
    ) async throws -> [URL] {
        let renamedURLs = try await Task.detached {
            try FileOperations().batchRename(originals, options: options)
        }.value
        let mapping = Dictionary(uniqueKeysWithValues: zip(originals, renamedURLs).map {
            ($0.lastPathComponent, $1.lastPathComponent)
        })
        do {
            try await commentsIndex.renameItems(mapping, in: parent)
        } catch {
            try await rollBackBatchRename(renamed: renamedURLs, originals: originals)
            throw error
        }
        let colorMoves = zip(originals, renamedURLs).map {
            FolderColorPathMove(source: $0.0, destination: $0.1)
        }
        FolderColorStore.shared.remapSubtrees(colorMoves)
        return renamedURLs
    }

    private func rollBackBatchRename(renamed: [URL], originals: [URL]) async throws {
        let rollback = zip(renamed, originals).map {
            FileRenameMove(source: $0.0, destination: $0.1)
        }
        do {
            try await Task.detached {
                _ = try FileOperations().renameItems(rollback)
            }.value
        } catch {
            throw FileOperationError.failed(
                "Comments could not be migrated and the file rollback was incomplete: \(error.localizedDescription)"
            )
        }
    }

    private func registerBatchRenameUndo(originals: [URL], renamed: [URL], parent: URL) async {
        let undo = makeBatchRenameUndoCommand(
            sources: renamed,
            destinations: originals,
            parent: parent,
            commentsStore: commentsIndex
        )
        let colorMoves = zip(originals, renamed).map {
            FolderColorPathMove(source: $0.0, destination: $0.1)
        }
        let colorUndo = FolderColorStore.shared.remapUndoCommand(moves: colorMoves)
        let combinedUndo = UndoableOperation.grouped(
            label: undo.label,
            operations: [undo, colorUndo]
        )
        await FileUndoCoordinator.shared.registerDurably(combinedUndo, with: undoManager)
    }
}
