import Darwin
import Foundation

struct FolderSizeProgress: Equatable, Sendable {
    let visitedEntries: Int
    let files: Int
    let directories: Int
    let logicalBytes: Int64
    let allocatedBytes: Int64
    let unreadableEntries: Int
    let symbolicLinks: Int
}

/// Allocated bytes use filesystem block metadata and deduplicate hard links by device/inode.
/// APFS clones can share extents even when metadata reports blocks per inode; this is an estimate,
/// not exclusive physical ownership. Symbolic links are counted as link objects, never followed.
struct FolderSizeTypeUsage: Identifiable, Equatable, Sendable {
    let fileExtension: String
    let files: Int
    let logicalBytes: Int64
    var id: String { fileExtension }
}

struct FolderSizeLargestFile: Identifiable, Equatable, Sendable {
    let url: URL
    let logicalBytes: Int64
    var id: URL { url }
    var name: String { url.lastPathComponent }
}

struct FolderSizeResult: Equatable, Sendable {
    let files: Int
    let directories: Int
    let symbolicLinks: Int
    let unreadableEntries: Int
    let logicalBytes: Int64
    let allocatedBytes: Int64
    let typeUsage: [FolderSizeTypeUsage]
    let largestFiles: [FolderSizeLargestFile]
}

private struct FolderSizeTypeAccumulator {
    var files = 0
    var logicalBytes: Int64 = 0
}

enum FolderSizeError: LocalizedError, Equatable {
    case notDirectory(URL)
    case unavailable(URL)

    var errorDescription: String? {
        switch self {
        case .notDirectory(let url): "The selected location is not a folder: \(url.path)"
        case .unavailable(let url): "The folder could not be enumerated: \(url.path)"
        }
    }
}

struct FolderSizeService: Sendable {
    func calculate(
        _ directory: URL,
        onProgress: @escaping @MainActor @Sendable (FolderSizeProgress) -> Void = { _ in }
    ) async throws -> FolderSizeResult {
        let worker = Task.detached(priority: .utility) {
            try await Self.perform(directory, onProgress: onProgress)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private struct Accumulator {
        var visitedEntries = 0
        var files = 0
        var directories = 0
        var symbolicLinks = 0
        var unreadableEntries = 0
        var logicalBytes: Int64 = 0
        var allocatedBytes: Int64 = 0
        var identities = Set<String>()
        var byExtension: [String: FolderSizeTypeAccumulator] = [:]
        var largestFiles: [FolderSizeLargestFile] = []

        var progress: FolderSizeProgress {
            FolderSizeProgress(
                visitedEntries: visitedEntries,
                files: files,
                directories: directories,
                logicalBytes: logicalBytes,
                allocatedBytes: allocatedBytes,
                unreadableEntries: unreadableEntries,
                symbolicLinks: symbolicLinks
            )
        }

        var result: FolderSizeResult {
            FolderSizeResult(
                files: files,
                directories: directories,
                symbolicLinks: symbolicLinks,
                unreadableEntries: unreadableEntries,
                logicalBytes: logicalBytes,
                allocatedBytes: allocatedBytes,
                typeUsage: byExtension.map { key, value in
                    FolderSizeTypeUsage(fileExtension: key, files: value.files, logicalBytes: value.logicalBytes)
                }.sorted {
                    if $0.logicalBytes == $1.logicalBytes {
                        return $0.fileExtension.localizedStandardCompare($1.fileExtension) == .orderedAscending
                    }
                    return $0.logicalBytes > $1.logicalBytes
                }.prefix(8).map { $0 },
                largestFiles: largestFiles
            )
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func perform(
        _ directory: URL,
        onProgress: @escaping @MainActor @Sendable (FolderSizeProgress) -> Void
    ) async throws -> FolderSizeResult {
        try Task.checkCancellation()
        var rootMetadata = stat()
        let rootStatus = directory.path.withCString { lstat($0, &rootMetadata) }
        guard rootStatus == 0 else { throw FolderSizeError.unavailable(directory) }
        guard rootMetadata.st_mode & S_IFMT == S_IFDIR else {
            throw FolderSizeError.notDirectory(directory)
        }

        let errors = FolderSizeErrorCounter()
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, _ in errors.increment(); return true }
        ) else {
            throw FolderSizeError.unavailable(directory)
        }

        var totals = Accumulator()
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            totals.visitedEntries += 1
            var metadata = stat()
            let result = url.path.withCString { lstat($0, &metadata) }
            if result != 0 {
                totals.unreadableEntries += 1
            } else {
                let kind = metadata.st_mode & S_IFMT
                let identity = "\(metadata.st_dev):\(metadata.st_ino)"
                let blockCount = max(0, Int64(metadata.st_blocks))
                let blocks = blockCount > Int64.max / 512 ? Int64.max : blockCount * 512
                switch kind {
                case S_IFDIR:
                    totals.directories += 1
                case S_IFREG:
                    totals.files += 1
                    let logicalBytes = max(0, Int64(metadata.st_size))
                    totals.logicalBytes = saturatedAdd(totals.logicalBytes, logicalBytes)
                    if totals.identities.insert(identity).inserted { totals.allocatedBytes = saturatedAdd(totals.allocatedBytes, blocks) }
                    let fileExtension = url.pathExtension.isEmpty ? "No extension" : ".\(url.pathExtension.lowercased())"
                    var usage = totals.byExtension[fileExtension] ?? FolderSizeTypeAccumulator()
                    usage.files += 1
                    usage.logicalBytes = saturatedAdd(usage.logicalBytes, logicalBytes)
                    totals.byExtension[fileExtension] = usage
                    totals.largestFiles.append(FolderSizeLargestFile(url: url, logicalBytes: logicalBytes))
                    totals.largestFiles.sort { $0.logicalBytes > $1.logicalBytes }
                    if totals.largestFiles.count > 8 { totals.largestFiles.removeLast() }
                case S_IFLNK:
                    totals.symbolicLinks += 1
                    totals.logicalBytes = saturatedAdd(totals.logicalBytes, max(0, Int64(metadata.st_size)))
                    if totals.identities.insert(identity).inserted {
                        totals.allocatedBytes = saturatedAdd(totals.allocatedBytes, blocks)
                    }
                    enumerator.skipDescendants()
                default:
                    break
                }
            }
            if totals.visitedEntries.isMultiple(of: 256) {
                totals.unreadableEntries += errors.count
                await onProgress(totals.progress)
                totals.unreadableEntries -= errors.count
            }
        }
        totals.unreadableEntries += errors.count
        try Task.checkCancellation()
        await onProgress(totals.progress)
        return totals.result
    }

    private static func saturatedAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

private final class FolderSizeErrorCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }
}
