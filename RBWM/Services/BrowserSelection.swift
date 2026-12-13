import AppKit
import Foundation

/// Result of applying the same click-modifier rules in Grid and Columns modes.
struct BrowserSelectionResult {
    let selectedIDs: Set<FileItem.ID>
    let anchorID: FileItem.ID?
}

/// Finder-style selection behavior shared by the visual browsing modes.
enum BrowserSelection {
    static func applying(
        itemID: FileItem.ID,
        orderedIDs: [FileItem.ID],
        currentSelection: Set<FileItem.ID>,
        anchorID: FileItem.ID?,
        modifiers: NSEvent.ModifierFlags
    ) -> BrowserSelectionResult {
        var next = currentSelection
        var nextAnchor = anchorID

        if modifiers.contains(.shift),
           let anchorID,
           let start = orderedIDs.firstIndex(of: anchorID),
           let end = orderedIDs.firstIndex(of: itemID) {
            let lower = min(start, end)
            let upper = max(start, end)
            let range = Set(orderedIDs[lower...upper])
            if modifiers.contains(.command) {
                next.formUnion(range)
            } else {
                next = range
            }
        } else if modifiers.contains(.command) {
            if next.contains(itemID) {
                next.remove(itemID)
            } else {
                next.insert(itemID)
            }
            nextAnchor = itemID
        } else {
            next = [itemID]
            nextAnchor = itemID
        }

        return BrowserSelectionResult(selectedIDs: next, anchorID: nextAnchor)
    }
}
