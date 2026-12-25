import AppKit
import Foundation
// Quick Look's Objective-C API is not Sendable-annotated in the macOS SDK.
@preconcurrency import QuickLookThumbnailing

/// Generates small, cached Quick Look thumbnails without unbounded memory growth.
enum ThumbnailService {
    private static let cache = ThumbnailDataCache()

    static func thumbnailData(
        for url: URL,
        size: CGSize,
        scale: CGFloat = 2,
        cacheVersion: String = ""
    ) async -> Data? {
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
            // CGFloat is not LosslessStringConvertible on all supported toolchains.
            // Converting to Double gives String a stable, supported representation.
            String(Double(safeScale))
        ].joined(separator: "|")

        if let cached = cache.data(for: cacheKey) {
            return cached
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: pointSize,
            scale: safeScale,
            representationTypes: .thumbnail
        )
        let generator = QLThumbnailGenerator.shared

        let generatedData: Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                generator.generateBestRepresentation(for: request) { representation, _ in
                    guard let representation else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let bitmap = NSBitmapImageRep(cgImage: representation.cgImage)
                    guard let data = bitmap.representation(using: .png, properties: [:]) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    cache.insert(data, for: cacheKey)
                    continuation.resume(returning: data)
                }
            }
        } onCancel: {
            generator.cancel(request)
        }

        guard !Task.isCancelled else { return nil }
        return generatedData
    }
}

/// NSCache is thread-safe; this wrapper makes that guarantee explicit to Swift concurrency.
private final class ThumbnailDataCache: @unchecked Sendable {
    private let storage = NSCache<NSString, NSData>()

    init() {
        storage.countLimit = 96
        storage.totalCostLimit = 64 * 1_024 * 1_024
    }

    func data(for key: String) -> Data? {
        guard let value = storage.object(forKey: key as NSString) else { return nil }
        return Data(referencing: value)
    }

    func insert(_ data: Data, for key: String) {
        storage.setObject(data as NSData, forKey: key as NSString, cost: data.count)
    }
}
