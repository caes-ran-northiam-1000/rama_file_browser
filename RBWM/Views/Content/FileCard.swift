import SwiftUI

/// Compact dynamic file preview and label used by the grid view.
struct FileCard: View {
    let item: FileItem
    var isSelected = false
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    @Environment(\.rbwmTextScale) private var textScale
    @State private var isHovered = false

    private var cellSize: CGSize {
        CGSize(width: Metrics.fileIconCell.width * cardSize.scale,
               height: Metrics.fileIconCell.height * cardSize.scale)
    }

    var body: some View {
        VStack(spacing: 6) {
            SystemFileIcon(item: item, size: 40 * cardSize.scale)
            Text(item.name)
                .font(.system(size: 11 * textScale * cardSize.scale))
                .foregroundStyle(Color.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: cellSize.width - 16)
        }
        .iconItemHighlight(isSelected: isSelected, isHovered: isHovered, radius: cornerStyle.fileRadius)
        .frame(width: cellSize.width, height: cellSize.height)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    private var accessibilityText: String {
        [item.name, item.kind].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

#if DEBUG
#Preview {
    HStack(spacing: 16) {
        FileCard(item: PreviewFixtures.fileItems[0])
        FileCard(item: PreviewFixtures.longNameItem, isSelected: true)
    }
    .padding()
}
#endif
