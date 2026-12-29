import SwiftUI

/// Compact folder icon and label used by the grid view.
struct FolderCard: View {
    let item: FileItem
    var isSelected = false
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var labelPosition: LabelPosition = .bottom
    var showItemInfo = false
    @Environment(\.rbwmTextScale) private var textScale
    @Environment(\.rbwmFontFace) private var fontFace
    @Environment(FolderColorStore.self) private var folderColors
    @State private var isHovered = false

    private var cellSize: CGSize {
        CGSize(width: Metrics.folderIconCell.width * cardSize.scale,
               height: (Metrics.folderIconCell.height + (showItemInfo ? 18 : 0)) * cardSize.scale)
    }

    var body: some View {
        Group {
            if labelPosition == .right {
                HStack(spacing: 8) {
                    SystemFileIcon(item: item, size: 48 * cardSize.scale)
                    titleAndInfo
                }
            } else {
                VStack(spacing: 7) {
                    SystemFileIcon(item: item, size: 48 * cardSize.scale)
                    titleAndInfo
                }
            }
        }
        .iconItemHighlight(isSelected: isSelected, isHovered: isHovered, radius: cornerStyle.folderRadius)
        .frame(width: cellSize.width, height: cellSize.height)
        .overlay(alignment: .topTrailing) {
            if let folderColor = folderColors.color(for: item.url) {
                Circle()
                    .fill(folderColor.swatch)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.primary.opacity(0.16), lineWidth: 0.7))
                    .padding(5)
                    .accessibilityLabel("\(folderColor.title) folder color")
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    private var titleAndInfo: some View {
        VStack(alignment: labelPosition == .bottom ? .center : .leading, spacing: 2) {
            Text(item.name)
                .font(MainFontCatalog.font(
                    faceName: fontFace,
                    size: 13 * textScale * cardSize.scale,
                    weight: .medium
                ))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(labelPosition == .bottom ? .center : .leading)
                .foregroundStyle(Color.textPrimary)
            if showItemInfo {
                Text(itemInfo)
                    .font(MainFontCatalog.font(faceName: fontFace, size: 9 * textScale * cardSize.scale))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: labelPosition == .bottom ? .center : .leading)
    }

    private var itemInfo: String {
        guard let modified = item.modified else { return item.kind }
        return "\(item.kind) · Modified \(modified.formatted(date: .abbreviated, time: .omitted))"
    }

    private var accessibilityLabel: String { "\(item.name), Folder" }
}

#if DEBUG
#Preview {
    HStack(spacing: 16) {
        FolderCard(item: PreviewFixtures.folderItems[0],
                   isSelected: true,
                   cardSize: .medium)
        FolderCard(item: PreviewFixtures.folderItems[1])
    }
    .environment(FolderColorStore.shared)
    .padding()
}
#endif
