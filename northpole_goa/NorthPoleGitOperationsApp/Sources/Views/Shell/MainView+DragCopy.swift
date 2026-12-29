import Foundation
import SwiftUI

/// Batch copy/duplicate entry points shared by clipboard and Option-drag workflows.
@MainActor
extension MainView {
    func duplicateItems(_ urls: [URL], in tab: TabModel) {
        var seen = Set<String>()
        let uniqueURLs = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
        guard !uniqueURLs.isEmpty else { return }
        Task {
            var successful: [URL] = []
            var undoOperations: [UndoableOperation] = []
            let result = await fileOperationCenter.runBatch(title: "Duplicating items", items: uniqueURLs) { url in
                let (duplicateURL, undoOperation) = try await Task.detached {
                    try FileOperations().duplicateUndoable(url)
                }.value
                let colorCopies = [FolderColorPathMove(source: url, destination: duplicateURL)]
                FolderColorStore.shared.copySubtrees(colorCopies)
                let colorUndo = FolderColorStore.shared.copyUndoCommand(copies: colorCopies)
                let combinedUndo = UndoableOperation.grouped(
                    label: undoOperation.label,
                    operations: [undoOperation, colorUndo]
                )
                undoOperations.append(combinedUndo)
                successful.append(url)
            }

            await registerUndoBatch(undoOperations, action: "Duplicate")
            for url in successful {
                postFolderContentsChanged(url.deletingLastPathComponent())
                recordActivity(.duplicate, url.lastPathComponent, at: url)
            }
            if !successful.isEmpty {
                await refreshTab(id: tab.id)
            }
            if let message = result.errorMessage {
                showErrorMessage(message)
            }
        }
    }

}
