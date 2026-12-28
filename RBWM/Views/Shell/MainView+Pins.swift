import Foundation
import SwiftUI

/// Favorite and pinned-item mutations with state-checked session-local undo.
@MainActor
extension MainView {
    func addFavorite(_ item: FileItem) {
        Task {
            do {
                let existing = await SidebarStore.shared.urls()
                try await SidebarStore.shared.add(item.url)
                if !existing.contains(where: { $0.standardizedFileURL == item.url.standardizedFileURL }) {
                    FileUndoCoordinator.shared.register(
                        sidebarFavoriteUndoCommand(item.url, currentStateIsAdded: true),
                        with: undoManager
                    )
                }
            } catch {
                showError(error)
            }
        }
    }

    func updatePinnedItem(_ item: FileItem, isPinned: Bool) {
        Task {
            do {
                let existing = try await PinnedStore.shared.pinnedURLs()
                let wasPinned = existing.contains(where: { $0.standardizedFileURL == item.url.standardizedFileURL })
                try await PinnedStore.shared.setPinned(item.url, isPinned: isPinned)
                if wasPinned != isPinned {
                    FileUndoCoordinator.shared.register(
                        pinnedItemUndoCommand(item.url, currentStateIsPinned: isPinned),
                        with: undoManager
                    )
                }
            } catch {
                showError(error)
            }
        }
    }
}
