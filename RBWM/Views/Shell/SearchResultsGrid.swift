import AppKit
import SwiftUI

/// Reusable card-grid presentation for the standalone and embedded Search surfaces.
@MainActor
struct SearchResultsGrid<MenuContent: View>: View {
    let results: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    let pinnedPaths: Set<String>
    let onOpen: (FileItem) -> Void
    let menuContent: ([FileItem]) -> MenuContent

    private var selectedItems: [FileItem] {
        results.filter { selection.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 188), spacing: 12)], spacing: 12) {
                ForEach(results) { item in
                    SearchResultCard(
                        item: item,
                        isSelected: selection.contains(item.id),
                        isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path),
                        onSelect: { select(item) },
                        onOpen: { onOpen(item) },
                        menuContent: { menuContent(contextItems(for: item)) }
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func contextItems(for item: FileItem) -> [FileItem] {
        guard selection.contains(item.id), !selectedItems.isEmpty else { return [item] }
        return selectedItems
    }

    private func select(_ item: FileItem) {
        if NSEvent.modifierFlags.contains(.command) {
            if selection.contains(item.id) {
                selection.remove(item.id)
            } else {
                selection.insert(item.id)
            }
        } else {
            selection = [item.id]
        }
    }
}

@MainActor
private struct SearchResultCard<MenuContent: View>: View {
    let item: FileItem
    let isSelected: Bool
    let isPinned: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let menuContent: () -> MenuContent

    var body: some View {
        FileItemGridCard(item: item, isSelected: isSelected, isPinned: isPinned)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onOpen() }
        .contextMenu { menuContent() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(item.isDirectory ? "folder" : item.kind), \(locationText)")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier("search.result.\(item.id)")
        .help("Click to select · Double-click to open")
        .draggable(item.url)
        .rbwmAnimate(isSelected, using: RBWMMotion.selection)
        .rbwmSurfaceMotion()
    }

    private var locationText: String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}
