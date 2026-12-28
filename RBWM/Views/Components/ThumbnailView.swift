import AppKit
import SwiftUI

/// Displays a cached Quick Look thumbnail when available, with a standard file icon fallback.
struct ThumbnailView: View {
    let item: FileItem
    var size: CGFloat = 40

    @State private var thumbnailImage: ThumbnailImage?

    private var requestID: String {
        "\(item.url.standardizedFileURL.path)|\(item.size ?? -1)|\(item.modified?.timeIntervalSince1970 ?? 0)|\(size)"
    }

    var body: some View {
        Group {
            if let thumbnailImage {
                Image(decorative: thumbnailImage.cgImage, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .transition(.opacity)
                    .accessibilityLabel("Preview of \(item.name)")
            } else {
                SystemFileIcon(item: item, size: size)
            }
        }
        .rbwmAnimate(thumbnailImage != nil, using: RBWMMotion.content)
        .task(id: requestID) {
            thumbnailImage = nil
            guard FeatureFlags.thumbnailsEnabled, !item.isDirectory else { return }
            let revision = "\(item.size ?? -1)|\(item.modified?.timeIntervalSince1970 ?? 0)"
            let image = await ThumbnailService.thumbnailImage(
                for: item.url,
                size: CGSize(width: size, height: size),
                cacheVersion: revision
            )
            guard !Task.isCancelled else { return }
            thumbnailImage = image
        }
        .onDisappear {
            thumbnailImage = nil
        }
    }
}

#if DEBUG
#Preview {
    HStack(spacing: 16) {
        ThumbnailView(item: PreviewFixtures.fileItems[0], size: 56)
        ThumbnailView(item: PreviewFixtures.folderItems[0], size: 56)
    }
    .padding()
}
#endif
