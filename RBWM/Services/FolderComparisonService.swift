import CryptoKit
import Darwin
import Foundation

enum FolderComparisonStatus: String, Codable, Sendable {
    case leftOnly
    case rightOnly
    case identical
    case different
}

struct FolderComparisonEntry: Identifiable, Equatable, Sendable {
    let relativePath: String
    let status: FolderComparisonStatus
    let leftURL: URL?
    let rightURL: URL?
    let leftSize: Int64?
    let rightSize: Int64?

    var id: String { relativePath }
}

struct FolderComparisonResult: Equatable, Sendable {
    let leftRoot: URL
    let rightRoot: URL
    let entries: [FolderComparisonEntry]
    let wasTruncated: Bool

    func count(for status: FolderComparisonStatus) -> Int {
        entries.filter { $0.status == status }.count
    }
}

enum FolderComparisonDirection: String, CaseIterable, Hashable, Sendable {
    case leftToRight
    case rightToLeft
    case twoWay
}

struct FolderSyncAction: Identifiable, Equatable, Sendable {
    let relativePath: String
    let source: URL
    let destination: URL
    let byteEstimate: Int64
    var id: String { relativePath }
}

struct FolderSyncConflict: Identifiable, Equatable, Sendable {
    let relativePath: String
    let leftURL: URL
    let rightURL: URL
    var id: String { relativePath }
}

struct FolderSynchronizationPlan: Equatable, Sendable {
    let direction: FolderComparisonDirection
    let actions: [FolderSyncAction]
    let conflicts: [FolderSyncConflict]
    let destructiveChanges: [String]

    var estimatedBytes: Int64 {
        actions.reduce(Int64(0)) { total, action in
            let (sum, overflow) = total.addingReportingOverflow(action.byteEstimate)
            return overflow ? Int64.max : sum
        }
    }
}

enum FolderComparisonError: Error, Equatable, LocalizedError {
    case invalidRoot(URL)
    case unavailable(URL)

    var errorDescription: String? {
        switch self {
        case .invalidRoot(let url): "The comparison location is not a readable folder: \(url.path)"
        case .unavailable(let url): "The folder could not be enumerated: \(url.path)"
        }
    }
}

/// Compares relative paths and metadata, with optional streaming SHA-256 verification.
/// Symlinks are recorded as link objects and never followed.
struct FolderComparisonService: Sendable {
    static let defaultEntryLimit = 100_000

    private struct ManifestEntry: Sendable {
        let url: URL
        let isDirectory: Bool
        let isSymlink: Bool
        let size: Int64
        let modified: Date?
        let digest: String?
    }

    func compare(
        left: URL,
        right: URL,
        includeContentHashes: Bool = false,
        entryLimit: Int = Self.defaultEntryLimit
    ) async throws -> FolderComparisonResult {
        let worker = Task.detached(priority: .utility) {
            let leftManifest = try Self.manifest(
                root: left, includeContentHashes: includeContentHashes, entryLimit: entryLimit
            )
            let rightManifest = try Self.manifest(
                root: right, includeContentHashes: includeContentHashes, entryLimit: entryLimit
            )
            let paths = Set(leftManifest.entries.keys).union(rightManifest.entries.keys).sorted()
            let entries = paths.compactMap { path -> FolderComparisonEntry? in
                let leftEntry = leftManifest.entries[path]
                let rightEntry = rightManifest.entries[path]
                let status: FolderComparisonStatus
                if leftEntry == nil {
                    status = .rightOnly
                } else if rightEntry == nil {
                    status = .leftOnly
                } else if Self.equivalent(leftEntry!, rightEntry!) {
                    status = .identical
                } else {
                    status = .different
                }
                return FolderComparisonEntry(
                    relativePath: path,
                    status: status,
                    leftURL: leftEntry?.url,
                    rightURL: rightEntry?.url,
                    leftSize: leftEntry?.size,
                    rightSize: rightEntry?.size
                )
            }
            return FolderComparisonResult(
                leftRoot: left.standardizedFileURL,
                rightRoot: right.standardizedFileURL,
                entries: entries,
                wasTruncated: leftManifest.truncated || rightManifest.truncated
            )
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func synchronizationPlan(
        from comparison: FolderComparisonResult,
        direction: FolderComparisonDirection
    ) -> FolderSynchronizationPlan {
        var actions: [FolderSyncAction] = []
        var conflicts: [FolderSyncConflict] = []

        for entry in comparison.entries {
            switch entry.status {
            case .identical:
                continue
            case .different:
                if let leftURL = entry.leftURL, let rightURL = entry.rightURL {
                    conflicts.append(FolderSyncConflict(
                        relativePath: entry.relativePath, leftURL: leftURL, rightURL: rightURL
                    ))
                }
            case .leftOnly:
                if direction == .leftToRight || direction == .twoWay,
                   let source = entry.leftURL {
                    actions.append(FolderSyncAction(
                        relativePath: entry.relativePath,
                        source: source,
                        destination: comparison.rightRoot.appendingPathComponent(entry.relativePath),
                        byteEstimate: entry.leftSize ?? 0
                    ))
                }
            case .rightOnly:
                if direction == .rightToLeft || direction == .twoWay,
                   let source = entry.rightURL {
                    actions.append(FolderSyncAction(
                        relativePath: entry.relativePath,
                        source: source,
                        destination: comparison.leftRoot.appendingPathComponent(entry.relativePath),
                        byteEstimate: entry.rightSize ?? 0
                    ))
                }
            }
        }

        // Copy a missing directory once as a complete subtree; do not enqueue its descendants again.
        actions.sort {
            let leftDepth = $0.relativePath.split(separator: "/").count
            let rightDepth = $1.relativePath.split(separator: "/").count
            return leftDepth == rightDepth
                ? $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
                : leftDepth < rightDepth
        }
        var roots: [FolderSyncAction] = []
        for action in actions {
            let covered = roots.contains {
                action.relativePath.hasPrefix($0.relativePath + "/")
            }
            if !covered { roots.append(action) }
        }

        return FolderSynchronizationPlan(
            direction: direction,
            actions: roots,
            conflicts: conflicts,
            destructiveChanges: []
        )
    }

    func apply(_ plan: FolderSynchronizationPlan) throws -> [URL] {
        var completed: [URL] = []
        for action in plan.actions {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(
                at: action.destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            // FileOperations uses staging and atomic no-replace publication. If the destination
            // appears after planning, the existing item is preserved and a keep-both name is used.
            let copied = try FileOperations().transfer(
                action.source,
                into: action.destination.deletingLastPathComponent(),
                copy: true
            )
            completed.append(copied)
        }
        return completed
    }

    private struct Manifest: Sendable {
        let entries: [String: ManifestEntry]
        let truncated: Bool
    }

    private static func manifest(
        root: URL,
        includeContentHashes: Bool,
        entryLimit: Int
    ) throws -> Manifest {
        var rootInfo = stat()
        guard root.path.withCString({ lstat($0, &rootInfo) }) == 0,
              rootInfo.st_mode & S_IFMT == S_IFDIR else {
            throw FolderComparisonError.invalidRoot(root)
        }
        var enumerationError = false
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: { _, _ in enumerationError = true; return true }
        ) else {
            throw FolderComparisonError.unavailable(root)
        }

        let rootPath = root.standardizedFileURL.path
        var entries: [String: ManifestEntry] = [:]
        var truncated = false
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            var info = stat()
            guard url.path.withCString({ lstat($0, &info) }) == 0 else { continue }
            let kind = info.st_mode & S_IFMT
            let isDirectory = kind == S_IFDIR
            let isSymlink = kind == S_IFLNK
            guard isDirectory || isSymlink || kind == S_IFREG else { continue }
            if isSymlink { enumerator.skipDescendants() }
            let fullPath = url.standardizedFileURL.path
            guard fullPath.hasPrefix(rootPath == "/" ? "/" : rootPath + "/") else { continue }
            let relative = String(fullPath.dropFirst(rootPath == "/" ? 1 : rootPath.count + 1))
            guard !relative.isEmpty else { continue }
            if entries.count >= max(1, entryLimit) {
                truncated = true
                break
            }
            let modified = Date(
                timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
                    + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
            )
            let size = isDirectory ? 0 : max(0, Int64(info.st_size))
            let digest = includeContentHashes && kind == S_IFREG ? hashFile(url) : nil
            entries[relative] = ManifestEntry(
                url: url, isDirectory: isDirectory, isSymlink: isSymlink,
                size: size, modified: modified, digest: digest
            )
        }
        guard !enumerationError || !entries.isEmpty else {
            throw FolderComparisonError.unavailable(root)
        }
        return Manifest(entries: entries, truncated: truncated)
    }

    private static func equivalent(_ lhs: ManifestEntry, _ rhs: ManifestEntry) -> Bool {
        if lhs.isDirectory || rhs.isDirectory {
            return lhs.isDirectory == rhs.isDirectory
        }
        guard lhs.isSymlink == rhs.isSymlink, lhs.size == rhs.size else { return false }
        if let leftDigest = lhs.digest, let rightDigest = rhs.digest {
            return leftDigest == rightDigest
        }
        return lhs.modified == rhs.modified
    }

    private static func hashFile(_ url: URL) -> String? {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        while true {
            if Task.isCancelled { return nil }
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            hasher.update(data: Data(buffer.prefix(count)))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
