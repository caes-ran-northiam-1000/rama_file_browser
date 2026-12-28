import Foundation

/// Session-local undo commands for the two persisted pin collections.
/// The operation checks the current state before changing it, so it never silently
/// overwrites an external or later user change to a favorite/pin.
func sidebarFavoriteUndoCommand(
    _ folder: URL,
    currentStateIsAdded: Bool
) -> UndoableOperation {
    UndoableOperation(
        label: currentStateIsAdded ? "Add to Favorites" : "Remove from Favorites"
    ) {
        let existing = await SidebarStore.shared.urls().contains {
            $0.standardizedFileURL == folder.standardizedFileURL
        }
        guard existing == currentStateIsAdded else {
            throw FileOperationError.failed(
                "Favorite status for \(folder.lastPathComponent) changed outside this undo action."
            )
        }
        if currentStateIsAdded {
            try await SidebarStore.shared.remove(folder)
        } else {
            try await SidebarStore.shared.add(folder)
        }
        return sidebarFavoriteUndoCommand(folder, currentStateIsAdded: !currentStateIsAdded)
    }
}

func pinnedItemUndoCommand(
    _ url: URL,
    currentStateIsPinned: Bool
) -> UndoableOperation {
    UndoableOperation(
        label: currentStateIsPinned ? "Pin Item" : "Unpin Item"
    ) {
        let existing = try await PinnedStore.shared.pinnedURLs()
        let isPinned = existing.contains { $0.standardizedFileURL == url.standardizedFileURL }
        guard isPinned == currentStateIsPinned else {
            throw FileOperationError.failed(
                "Pin status for \(url.lastPathComponent) changed outside this undo action."
            )
        }
        try await PinnedStore.shared.setPinned(url, isPinned: !currentStateIsPinned)
        return pinnedItemUndoCommand(url, currentStateIsPinned: !currentStateIsPinned)
    }
}
