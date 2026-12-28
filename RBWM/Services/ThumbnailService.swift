import AppKit
import Foundation
// Quick Look's Objective-C API is not Sendable-annotated in the macOS SDK.
@preconcurrency import QuickLookThumbnailing

/// Generates bounded, cached Quick Look images without an intermediate PNG encode/decode.
enum ThumbnailService {
    private static let cache = ThumbnailImageCache()

    static func thumbnailImage(
        for url: URL,
        size: CGSize,
        scale: CGFloat = 2,
        cacheVersion: String = ""
    ) async -> CGImage? {
        guard !Task.isCancelled else { return nil }

        let pointSize = CGSize(
            width: min(max(size.width, 1), 512),
            height: min(max(size.height, 1), 512)
        )
        let safeScale = min(max(scale, 1), 2)
        let cacheKey = [
            url.standardizedFileURL.path,
            cacheVersion,
            String(Int(pointSize.width)),
            String(Int(pointSize.height)),
            String(Double(safeScale))
        ].joined(separator: "|")

        if let cached = cache.image(for: cacheKey) {
            return cached
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: pointSize,
            scale: safeScale,
            representationTypes: .thumbnail
        )
        let generator = QLThumbnailGenerator.shared

        let generatedImage: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                generator.generateBestRepresentation(for: request) { representation, _ in
                    guard let image = representation?.cgImage else {
                        continuation.resume(returning: nil)
                        return
                    }
                    cache.insert(image, for: cacheKey)
                    continuation.resume(returning: image)
                }
            }
        } onCancel: {
            generator.cancel(request)
        }

        guard !Task.isCancelled else { return nil }
        return generatedImage
    }
}

/// NSCache is thread-safe; this wrapper makes that guarantee explicit to Swift concurrency.
private final class ThumbnailImageCache: @unchecked Sendable {
    private let storage = NSCache<NSString, ThumbnailImageBox>()

    init() {
        storage.countLimit = 96
        storage.totalCostLimit = 64 * 1_024 * 1_024
    }

    func image(for key: String) -> CGImage? {
        storage.object(forKey: key as NSString)?.image
    }

    func insert(_ image: CGImage, for key: String) {
        let cost = image.bytesPerRow * image.height
        storage.setObject(
            ThumbnailImageBox(image: image),
            forKey: key as NSString,
            cost: cost
        )
    }
}

private final class ThumbnailImageBox: NSObject, @unchecked Sendable {
    let image: CGImage

    init(image: CGImage) {
        self.image = image
    }
}
