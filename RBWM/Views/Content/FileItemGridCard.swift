import SwiftUI

/// Shared card presentation for the browser and Search grids.
struct FileItemGridCard: View {
    let item: FileItem
    var isSelected = false
    var isPinned = false
    var showIconPreview = false
    var folderColor: FolderColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(item.isDirectory ? Color.themeAccent.opacity(0.12) : Color.primary.opacity(0.055))
                    icon
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let folderColor {
                        Circle()
                            .fill(folderColor.swatch)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.primary.opacity(0.16), lineWidth: 0.7))
                            .padding(5)
                    }
                }
                .frame(width: 46, height: 46)

                Spacer(minLength: 0)
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.themeAccent)
                        .padding(6)
                        .background(Color.themeAccent.opacity(0.1), in: Circle())
                }
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.themeAccent)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(locationText)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                HStack(spacing: 6) {
                    Text(item.isDirectory ? "Folder" : item.kind)
                    Spacer(minLength: 0)
                    Text(item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                    if !item.isDirectory, let size = item.size {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                }
                .font(.system(size: 9))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? Color.cardSelected : Color.cardBackground,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.themeAccent.opacity(0.65) : Color.primary.opacity(0.07),
                    lineWidth: isSelected ? 1.3 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .rbwmAnimate(isSelected, using: RBWMMotion.selection)
        .rbwmSurfaceMotion()
    }

    @ViewBuilder
    private var icon: some View {
        if showIconPreview, FeatureFlags.thumbnailsEnabled, !item.isDirectory {
            ThumbnailView(item: item, size: 28)
        } else {
            SystemFileIcon(item: item, size: 28)
        }
    }

    private var locationText: String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}
