import AppKit
import SwiftUI

/// Icon grid with separate folder and file sections.
struct GridContentView: View {
    let folders: [FileItem]
    let files: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var folderURL: URL?
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    var onDrop: ([URL], URL) -> Void = { _, _ in }

    @State private var selectionAnchorID: FileItem.ID?
    @State private var quickLookURL: URL?
    @FocusState private var contentFocused: Bool

    private var allItems: [FileItem] { folders + files }

    private var folderColumns: [GridItem] {
        [GridItem(.adaptive(minimum: Metrics.folderIconCell.width * cardSize.scale), spacing: Metrics.gridGap)]
    }

    private var fileColumns: [GridItem] {
        [GridItem(.adaptive(minimum: Metrics.fileIconCell.width * cardSize.scale), spacing: Metrics.gridGap)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !folders.isEmpty {
                    gridSection(title: String(localized: "grid.folders", defaultValue: "Folders"),
                            items: folders, columns: folderColumns) { item in
                        FolderCard(
                            item: item,
                            isSelected: selection.contains(item.id),
                            cardSize: cardSize,
                            cornerStyle: cornerStyle
                        )
                    }
                }
                if !files.isEmpty {
                    gridSection(title: String(localized: "grid.files", defaultValue: "Files"),
                            items: files, columns: fileColumns) { item in
                        FileCard(
                            item: item,
                            isSelected: selection.contains(item.id),
                            cardSize: cardSize,
                            cornerStyle: cornerStyle
                        )
                    }
                }
            }
            .padding(16)
        }
        .focusable()
        .focused($contentFocused)
        .focusEffectDisabled()
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard let folderURL else { return }
                    onBackgroundAction(.openInTerminal, folderURL)
                }
        }
        .contextMenu {
            if let folderURL {
                FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
            }
        }
        .quickLookPreview($quickLookURL, in: allItems.map(\.url))
        .onKeyPress(.space) {
            guard !selection.isEmpty else { return .ignored }
            if let selectedID = selection.first, let selectedItem = allItems.first(where: { $0.id == selectedID }) {
                quickLookURL = selectedItem.url
                return .handled
            }
            return .ignored
        }
    }

    private func select(_ item: FileItem) {
        let update = BrowserSelection.applying(
            itemID: item.id,
            orderedIDs: allItems.map(\.id),
            currentSelection: selection,
            anchorID: selectionAnchorID,
            modifiers: NSEvent.modifierFlags
        )
        selection = update.selectedIDs
        selectionAnchorID = update.anchorID
    }

    private func gridSection<Card: View>(
        title: String,
        items: [FileItem],
        columns: [GridItem],
        @ViewBuilder card: @escaping (FileItem) -> Card
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Color.textSecondary)
            LazyVGrid(columns: columns, spacing: Metrics.gridGap) {
                ForEach(items) { item in
                    card(item)
                        .contentShape(Rectangle())
                        .id(item.id)
                        .onTapGesture(count: 2) {
                            contentFocused = true
                            onOpen(item)
                        }
                        .onTapGesture {
                            contentFocused = true
                            select(item)
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Click to select. Double-click to open.")
                        .accessibilityAction(.default) {
                            contentFocused = true
                            onOpen(item)
                        }
                        .contextMenu { FileItemContextMenu(item: item, onAction: onAction, onQuickLook: { quickLookURL = $0.url }) }
                        .draggable(item.url)
                        .dropDestination(for: URL.self) { droppedURLs, _ in
                            guard item.isDirectory, !droppedURLs.isEmpty else { return false }
                            onDrop(droppedURLs, item.url)
                            return true
                        }
                }
            }
        }
    }

}

#if DEBUG
#Preview {
    GridContentView(folders: PreviewFixtures.folderItems, files: PreviewFixtures.fileItems,
                    selection: .constant([]))
        .frame(width: 940, height: 600)
}
#endif
