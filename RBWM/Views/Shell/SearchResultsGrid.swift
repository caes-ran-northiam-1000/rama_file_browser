import AppKit
import SwiftUI

/// Reusable card-grid presentation for the standalone and embedded Search surfaces.
@MainActor
struct SearchResultsGrid<MenuContent: View>: View {
    let results: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    let pinnedPaths: Set<String>
    let onDrop: (([URL], URL) -> Void)?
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
                        onDrop: onDrop,
                        dragPayload: FileURLBatch.dragPayload(
                            for: item.url,
                            selectedURLs: selectedItems.map(\.url)
                        ),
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
    let onDrop: (([URL], URL) -> Void)?
    let dragPayload: FileURLBatch
    let onSelect: () -> Void
    let onOpen: () -> Void
    let menuContent: () -> MenuContent
    @AppStorage("rbwm.clipboard.cutState") private var cutClipboardState = ""

    var body: some View {
        FileItemGridCard(item: item, isSelected: isSelected, isPinned: isPinned)
            .opacity(FileCutClipboard.contains(
                item.url,
                state: cutClipboardState,
                pasteboardChangeCount: NSPasteboard.general.changeCount
            ) ? 0.52 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onOpen() }
        .contextMenu { menuContent() }
        .overlay(alignment: .topTrailing) {
            NativeFileDragHandle(urls: dragPayload.urls)
                .padding(6)
        }
        .rbwmFileDropTarget(destination: item.url, isEnabled: item.isDirectory && onDrop != nil) { urls in
            onDrop?(urls, item.url)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(item.isDirectory ? "folder" : item.kind), \(locationText)")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier("search.result.\(item.id)")
        .help("Click to select · Double-click to open")
        .draggable(dragPayload, preview: { FileDragPreview(urls: dragPayload.urls) })
        .rbwmAnimate(isSelected, using: RBWMMotion.selection)
    }

    private var locationText: String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}
