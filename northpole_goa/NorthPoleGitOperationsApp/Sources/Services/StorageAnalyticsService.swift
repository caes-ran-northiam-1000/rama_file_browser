import Foundation

struct StorageAnalyticsChild: Identifiable, Equatable, Sendable {
    let url: URL
    let logicalBytes: Int64
    let fileCount: Int
    let directoryCount: Int
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

struct StorageAnalyticsReport: Equatable, Sendable {
    let root: URL
    let overall: FolderSizeResult
    let largestChildFolders: [StorageAnalyticsChild]
    let createdAt: Date

    var largestFiles: [FolderSizeLargestFile] { overall.largestFiles }
    var typeBreakdown: [FolderSizeTypeUsage] { overall.typeUsage }
}

/// Bounded drill-down over the existing cancellable folder-size engine. The root scan remains
/// authoritative; child scans are limited so a directory with thousands of subfolders stays usable.
struct StorageAnalyticsService: Sendable {
    func analyze(
        _ root: URL,
        maximumChildFolders: Int = 12,
        onProgress: @escaping @MainActor @Sendable (FolderSizeProgress) -> Void = { _ in }
    ) async throws -> StorageAnalyticsReport {
        let overall = try await FolderSizeService().calculate(root, onProgress: onProgress)
        try Task.checkCancellation()
        let children = try await FileSystemService().list(root, showHidden: true)
            .filter(\.isDirectory)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var summaries: [StorageAnalyticsChild] = []
        for child in children.prefix(max(0, maximumChildFolders)) {
            try Task.checkCancellation()
            do {
                let result = try await FolderSizeService().calculate(child.url)
                summaries.append(StorageAnalyticsChild(
                    url: child.url,
                    logicalBytes: result.logicalBytes,
                    fileCount: result.files,
                    directoryCount: result.directories
                ))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // One unreadable child should not discard the root report.
                continue
            }
        }
        return StorageAnalyticsReport(
            root: root.standardizedFileURL,
            overall: overall,
            largestChildFolders: summaries.sorted { $0.logicalBytes > $1.logicalBytes },
            createdAt: Date()
        )
    }
}
