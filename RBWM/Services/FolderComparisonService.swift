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
    case hashUnavailable(URL)

    var errorDescription: String? {
        switch self {
        case .invalidRoot(let url): "The comparison location is not a readable folder: \(url.path)"
        case .unavailable(let url): "The folder could not be enumerated: \(url.path)"
        case .hashUnavailable(let url): "The comparison could not read a file: \(url.path)"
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
            let entries = paths.compactMap { path in
                Self.comparisonEntry(
                    path: path,
                    left: leftManifest.entries[path],
                    right: rightManifest.entries[path]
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

    private static func comparisonEntry(
        path: String,
        left: ManifestEntry?,
        right: ManifestEntry?
    ) -> FolderComparisonEntry? {
        let status: FolderComparisonStatus
        switch (left, right) {
        case (.none, .none):
            return nil
        case (.none, .some):
            status = .rightOnly
        case (.some, .none):
            status = .leftOnly
        case (.some(let leftValue), .some(let rightValue)):
            status = equivalent(leftValue, rightValue) ? .identical : .different
        }
        return FolderComparisonEntry(
            relativePath: path,
            status: status,
            leftURL: left?.url,
            rightURL: right?.url,
            leftSize: left?.size,
            rightSize: right?.size
        )
    }

    static func synchronizationPlan(
        from comparison: FolderComparisonResult,
        direction: FolderComparisonDirection
    ) -> FolderSynchronizationPlan {
        var actions: [FolderSyncAction] = []
        var conflicts: [FolderSyncConflict] = []
        for entry in comparison.entries {
            appendPlanEntry(
                entry,
                comparison: comparison,
                direction: direction,
                actions: &actions,
                conflicts: &conflicts
            )
        }
        return FolderSynchronizationPlan(
            direction: direction,
            actions: collapseCoveredDirectories(actions),
            conflicts: conflicts,
            destructiveChanges: []
        )
    }

    private static func appendPlanEntry(
        _ entry: FolderComparisonEntry,
        comparison: FolderComparisonResult,
        direction: FolderComparisonDirection,
        actions: inout [FolderSyncAction],
        conflicts: inout [FolderSyncConflict]
    ) {
        switch entry.status {
        case .identical:
            break
        case .different:
            if let leftURL = entry.leftURL, let rightURL = entry.rightURL {
                conflicts.append(FolderSyncConflict(
                    relativePath: entry.relativePath,
                    leftURL: leftURL,
                    rightURL: rightURL
                ))
            }
        case .leftOnly:
            guard direction == .leftToRight || direction == .twoWay,
                  let source = entry.leftURL else { return }
            actions.append(FolderSyncAction(
                relativePath: entry.relativePath,
                source: source,
                destination: comparison.rightRoot.appendingPathComponent(entry.relativePath),
                byteEstimate: entry.leftSize ?? 0
            ))
        case .rightOnly:
            guard direction == .rightToLeft || direction == .twoWay,
                  let source = entry.rightURL else { return }
            actions.append(FolderSyncAction(
                relativePath: entry.relativePath,
                source: source,
                destination: comparison.leftRoot.appendingPathComponent(entry.relativePath),
                byteEstimate: entry.rightSize ?? 0
            ))
        }
    }

    private static func collapseCoveredDirectories(_ actions: [FolderSyncAction]) -> [FolderSyncAction] {
        let ordered = actions.sorted {
            let leftDepth = $0.relativePath.split(separator: "/").count
            let rightDepth = $1.relativePath.split(separator: "/").count
            if leftDepth != rightDepth { return leftDepth < rightDepth }
            return $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
        var roots: [FolderSyncAction] = []
        for action in ordered {
            let isCovered = roots.contains {
                action.relativePath.hasPrefix($0.relativePath + "/")
            }
            if !isCovered { roots.append(action) }
        }
        return roots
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
        try validateRoot(root)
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
            guard let value = try manifestEntry(
                at: url,
                rootPath: rootPath,
                includeContentHashes: includeContentHashes,
                enumerator: enumerator
            ) else { continue }
            if entries.count >= max(1, entryLimit) {
                truncated = true
                break
            }
            entries[value.relativePath] = value.entry
        }
        guard !enumerationError || !entries.isEmpty else {
            throw FolderComparisonError.unavailable(root)
        }
        return Manifest(entries: entries, truncated: truncated)
    }

    private static func validateRoot(_ root: URL) throws {
        var rootInfo = stat()
        guard root.path.withCString({ lstat($0, &rootInfo) }) == 0,
              rootInfo.st_mode & S_IFMT == S_IFDIR else {
            throw FolderComparisonError.invalidRoot(root)
        }
    }

    private static func manifestEntry(
        at url: URL,
        rootPath: String,
        includeContentHashes: Bool,
        enumerator: FileManager.DirectoryEnumerator
    ) throws -> (relativePath: String, entry: ManifestEntry)? {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        let isDirectory = kind == S_IFDIR
        let isSymlink = kind == S_IFLNK
        guard isDirectory || isSymlink || kind == S_IFREG else { return nil }
        if isSymlink { enumerator.skipDescendants() }

        let fullPath = url.standardizedFileURL.path
        let rootPrefix = rootPath == "/" ? "/" : rootPath + "/"
        guard fullPath.hasPrefix(rootPrefix) else { return nil }
        let relative = String(fullPath.dropFirst(rootPrefix.count))
        guard !relative.isEmpty else { return nil }

        let modified = Date(
            timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
                + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
        )
        let size = isDirectory ? 0 : max(0, Int64(info.st_size))
        let digest: String?
        if includeContentHashes && kind == S_IFREG {
            guard let verifiedDigest = hashFile(url, expectedIdentity: fileIdentity(from: info)) else {
                try Task.checkCancellation()
                throw FolderComparisonError.hashUnavailable(url)
            }
            digest = verifiedDigest
        } else {
            digest = nil
        }
        let entry = ManifestEntry(
            url: url,
            isDirectory: isDirectory,
            isSymlink: isSymlink,
            size: size,
            modified: modified,
            digest: digest
        )
        return (relative, entry)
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

    private static func hashFile(_ url: URL, expectedIdentity: FileIdentity) -> String? {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var initial = stat()
        guard fstat(descriptor, &initial) == 0,
              initial.st_mode & S_IFMT == S_IFREG,
              fileIdentity(from: initial) == expectedIdentity else {
            return nil
        }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1_048_576)
        var bytesRead: Int64 = 0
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
            let (nextBytesRead, overflow) = bytesRead.addingReportingOverflow(Int64(count))
            bytesRead = overflow ? Int64.max : nextBytesRead
        }

        var final = stat()
        guard fstat(descriptor, &final) == 0,
              fileIdentity(from: final) == expectedIdentity,
              bytesRead == Int64(expectedIdentity.size) else {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func fileIdentity(from info: stat) -> FileIdentity {
        let birth = Int64(info.st_birthtimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_birthtimespec.tv_nsec)
        let modification = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_mtimespec.tv_nsec)
        let change = Int64(info.st_ctimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_ctimespec.tv_nsec)
        return FileIdentity(
            device: info.st_dev,
            inode: info.st_ino,
            birthNanoseconds: birth,
            modificationNanoseconds: modification,
            changeNanoseconds: change,
            size: info.st_size
        )
    }
}
