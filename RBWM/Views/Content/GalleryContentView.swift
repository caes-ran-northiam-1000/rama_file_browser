import SwiftUI

/// Gallery view (Cmd-4), with Quick Look thumbnails and an inspector-friendly selection model.
struct GalleryContentView: View {
    let items: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    var onOpen: (FileItem) -> Void = { _ in }
    var onAction: (FileItem, FileItemAction) -> Void = { _, _ in }
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var folderURL: URL?
    var onBackgroundAction: (FolderBackgroundAction, URL) -> Void = { _, _ in }
    @Environment(\.rbwmTextScale) private var textScale
    @State private var hoveredItemID: FileItem.ID?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: Metrics.gridGap) {
                ForEach(items) { item in tile(for: item) }
            }
            .padding(16)
        }
        .background(Color.clear.contentShape(Rectangle()))
        .contextMenu {
            if let folderURL {
                FolderBackgroundContextMenu(folderURL: folderURL, onAction: onBackgroundAction)
            }
        }
    }

    private func tile(for item: FileItem) -> some View {
        let isSelected = selection.contains(item.id)
        let isHovered = hoveredItemID == item.id
        let tileSize = Metrics.galleryTile * cardSize.scale
        return VStack(spacing: 8) {
            ThumbnailView(item: item, size: 104 * cardSize.scale)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(item.name)
                .font(.system(size: 11 * textScale * cardSize.scale))
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .iconItemHighlight(isSelected: isSelected, isHovered: isHovered, radius: cornerStyle.fileRadius)
        .frame(width: tileSize, height: tileSize)
        .contentShape(Rectangle())
        .onHover { hovered in
            hoveredItemID = hovered ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
        }
        .onTapGesture(count: 2) { onOpen(item) }
        .onTapGesture { selection = [item.id] }
        .contextMenu { FileItemContextMenu(item: item, onAction: onAction) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.name)
    }
}

#if DEBUG
#Preview {
    GalleryContentView(items: PreviewFixtures.fileItems, selection: .constant([]))
        .frame(width: 940, height: 260)
}
#endif
