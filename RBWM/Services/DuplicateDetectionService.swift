import CryptoKit
import Foundation

struct DuplicateGroup: Identifiable, Hashable, Sendable {
    let sha256: String
    let size: Int64
    let urls: [URL]

    var id: String { "\(sha256)-\(size)" }
}

struct DuplicateScanResult: Sendable {
    let groups: [DuplicateGroup]
    let scannedFileCount: Int
    let hashedFileCount: Int
}

/// Finds byte-identical regular files by size first, then streaming SHA-256.
/// It never reads whole files into memory and never modifies the filesystem.
struct DuplicateDetectionService: Sendable {
    private static let chunkSize = 1_048_576
    private static let resourceKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey, .fileSizeKey
    ]
    private static let verificationKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey
    ]

    func scan(in root: URL, includingHidden: Bool = false) async throws -> DuplicateScanResult {
        let worker = Task.detached(priority: .utility) {
            try Self.scanSynchronously(in: root, includingHidden: includingHidden)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private struct CandidateFiles {
        var urlsBySize: [Int64: [URL]] = [:]
        var scannedFileCount = 0
    }

    private static func scanSynchronously(
        in root: URL,
        includingHidden: Bool
    ) throws -> DuplicateScanResult {
        let enumerator = try makeEnumerator(in: root, includingHidden: includingHidden)
        let candidates = try collectCandidates(from: enumerator)
        let grouped = try duplicateGroups(from: candidates.urlsBySize)
        return DuplicateScanResult(
            groups: grouped.groups,
            scannedFileCount: candidates.scannedFileCount,
            hashedFileCount: grouped.hashedFileCount
        )
    }

    private static func makeEnumerator(
        in root: URL,
        includingHidden: Bool
    ) throws -> FileManager.DirectoryEnumerator {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw DuplicateDetectionError.folderRequired
        }
        let options: FileManager.DirectoryEnumerationOptions = includingHidden
            ? [.skipsPackageDescendants]
            : [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options
        ) else {
            throw DuplicateDetectionError.unreadableFolder(root)
        }
        return enumerator
    }

    private static func collectCandidates(
        from enumerator: FileManager.DirectoryEnumerator
    ) throws -> CandidateFiles {
        var result = CandidateFiles()
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: resourceKeys)
            guard values?.isRegularFile == true,
                  values?.isSymbolicLink != true,
                  values?.isPackage != true,
                  let fileSize = values?.fileSize else {
                continue
            }
            result.scannedFileCount += 1
            result.urlsBySize[Int64(fileSize), default: []].append(url)
        }
        return result
    }

    private static func duplicateGroups(
        from candidatesBySize: [Int64: [URL]]
    ) throws -> (groups: [DuplicateGroup], hashedFileCount: Int) {
        var hashedFileCount = 0
        var groups: [DuplicateGroup] = []
        for size in candidatesBySize.keys.sorted() {
            try Task.checkCancellation()
            guard let candidates = candidatesBySize[size], candidates.count > 1 else { continue }
            let digests = try digests(for: candidates, hashedFileCount: &hashedFileCount)
            for (digest, urls) in digests where urls.count > 1 {
                groups.append(DuplicateGroup(
                    sha256: digest,
                    size: size,
                    urls: urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                ))
            }
        }
        groups.sort {
            if $0.size != $1.size { return $0.size > $1.size }
            return ($0.urls.first?.path ?? "") < ($1.urls.first?.path ?? "")
        }
        return (groups, hashedFileCount)
    }

    private static func digests(
        for urls: [URL],
        hashedFileCount: inout Int
    ) throws -> [String: [URL]] {
        var urlsByDigest: [String: [URL]] = [:]
        for url in urls {
            try Task.checkCancellation()
            urlsByDigest[try sha256(of: url), default: []].append(url)
            hashedFileCount += 1
        }
        return urlsByDigest
    }

    /// Rejects a file that changes type, size or modification date during hashing.
    private static func sha256(of url: URL) throws -> String {
        let before = try url.resourceValues(forKeys: verificationKeys)
        guard before.isRegularFile == true, before.isSymbolicLink != true else {
            throw DuplicateDetectionError.changedDuringScan(url)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            guard !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }

        let after = try url.resourceValues(forKeys: verificationKeys)
        guard after.isRegularFile == true,
              after.isSymbolicLink != true,
              before.fileSize == after.fileSize,
              before.contentModificationDate == after.contentModificationDate else {
            throw DuplicateDetectionError.changedDuringScan(url)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum DuplicateDetectionError: Error, Equatable, LocalizedError, Sendable {
    case folderRequired
    case unreadableFolder(URL)
    case changedDuringScan(URL)

    var errorDescription: String? {
        switch self {
        case .folderRequired:
            "Choose a folder to scan for duplicates."
        case .unreadableFolder(let url):
            "This folder couldn't be scanned: \(url.path)"
        case .changedDuringScan(let url):
            "\(url.lastPathComponent) changed while duplicates were being scanned. Run the scan again."
        }
    }
}
