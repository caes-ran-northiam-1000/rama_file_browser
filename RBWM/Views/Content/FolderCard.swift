import SwiftUI

/// Compact folder icon and label used by the grid view.
struct FolderCard: View {
    let item: FileItem
    var isSelected = false
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    @Environment(\.rbwmTextScale) private var textScale
    @State private var isHovered = false

    private var cellSize: CGSize {
        CGSize(width: Metrics.folderIconCell.width * cardSize.scale,
               height: Metrics.folderIconCell.height * cardSize.scale)
    }

    var body: some View {
        VStack(spacing: 7) {
            FileGlyph(glyph: FileGlyphMapping.folder, size: 48 * cardSize.scale)
            Text(item.name)
                .font(.system(size: 13 * textScale * cardSize.scale, weight: .medium))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.textPrimary)
                .frame(maxWidth: cellSize.width - 16)
        }
        .iconItemHighlight(isSelected: isSelected, isHovered: isHovered, radius: cornerStyle.folderRadius)
        .frame(width: cellSize.width, height: cellSize.height)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), Folder")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }
}

#if DEBUG
#Preview {
    HStack(spacing: 16) {
        FolderCard(item: PreviewFixtures.folderItems[0],
                   isSelected: true,
                   cardSize: .medium)
        FolderCard(item: PreviewFixtures.folderItems[1])
    }
    .padding()
}
#endif
