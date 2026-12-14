import SwiftUI

/// Compact dynamic file preview and label used by the grid view.
struct FileCard: View {
    let item: FileItem
    var isSelected = false
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var labelPosition: LabelPosition = .bottom
    var showItemInfo = false
    var showIconPreview = false
    @Environment(\.rbwmTextScale) private var textScale
    @Environment(\.rbwmFontFace) private var fontFace
    @State private var isHovered = false

    private var cellSize: CGSize {
        CGSize(width: Metrics.fileIconCell.width * cardSize.scale,
               height: (Metrics.fileIconCell.height + (showItemInfo ? 18 : 0)) * cardSize.scale)
    }

    var body: some View {
        Group {
            if labelPosition == .right {
                HStack(spacing: 8) {
                    icon
                    titleAndInfo
                }
            } else {
                VStack(spacing: 6) {
                    icon
                    titleAndInfo
                }
            }
        }
        .iconItemHighlight(isSelected: isSelected, isHovered: isHovered, radius: cornerStyle.fileRadius)
        .frame(width: cellSize.width, height: cellSize.height)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    @ViewBuilder
    private var icon: some View {
        if showIconPreview, FeatureFlags.thumbnailsEnabled, !item.isDirectory {
            ThumbnailView(item: item, size: 40 * cardSize.scale)
        } else {
            SystemFileIcon(item: item, size: 40 * cardSize.scale)
        }
    }

    private var titleAndInfo: some View {
        VStack(alignment: labelPosition == .bottom ? .center : .leading, spacing: 2) {
            Text(item.name)
                .font(MainFontCatalog.font(faceName: fontFace, size: 11 * textScale * cardSize.scale))
                .foregroundStyle(Color.textPrimary)
                .multilineTextAlignment(labelPosition == .bottom ? .center : .leading)
                .lineLimit(2)
                .truncationMode(.middle)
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
        let details = [item.kind, ByteFormat.string(from: item.size)].filter { !$0.isEmpty }
        if item.isDirectory, let modified = item.modified {
            return (details + ["Modified \(modified.formatted(date: .abbreviated, time: .omitted))"])
                .joined(separator: " · ")
        }
        return details.joined(separator: " · ")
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
