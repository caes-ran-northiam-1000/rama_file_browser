import Darwin
import Foundation

/// Estimates logical bytes without following symbolic links or loading file contents.
/// Estimates are intentionally snapshots: files may change while a transfer is running.
enum FileTransferEstimator {
    static func estimateBytes(for urls: [URL]) async -> [URL: Int64] {
        await Task.detached(priority: .utility) {
            var result: [URL: Int64] = [:]
            result.reserveCapacity(urls.count)
            for url in urls {
                if Task.isCancelled { break }
                result[url] = logicalBytes(at: url)
            }
            return result
        }.value
    }

    private static func logicalBytes(at root: URL) -> Int64 {
        var rootInfo = stat()
        guard root.path.withCString({ lstat($0, &rootInfo) }) == 0 else { return 0 }
        let kind = rootInfo.st_mode & S_IFMT
        guard kind == S_IFDIR else {
            return kind == S_IFREG || kind == S_IFLNK ? max(0, Int64(rootInfo.st_size)) : 0
        }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled { return total }
            var info = stat()
            guard url.path.withCString({ lstat($0, &info) }) == 0 else { continue }
            let childKind = info.st_mode & S_IFMT
            if childKind == S_IFLNK {
                enumerator.skipDescendants()
            }
            guard childKind == S_IFREG || childKind == S_IFLNK else { continue }
            let (next, overflow) = total.addingReportingOverflow(max(0, Int64(info.st_size)))
            total = overflow ? Int64.max : next
        }
        return total
    }
}
