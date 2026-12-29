import CryptoKit
import Darwin
import Foundation

struct DuplicateFileCandidate: Identifiable, Equatable, Sendable {
    let url: URL
    let size: Int64
    let modified: Date?
    let identity: FileIdentity

    var id: URL { url }
    var name: String { url.lastPathComponent }
}

private struct DuplicateHashResult: Equatable, Sendable {
    let digest: String
    let bytesRead: Int64
    let identity: FileIdentity
}

struct DuplicateFileGroup: Identifiable, Equatable, Sendable {
    let digest: String
    let sizePerFile: Int64
    let files: [DuplicateFileCandidate]

    var id: String { digest }

    var duplicateLogicalBytes: Int64 {
        let duplicateCount = Int64(max(0, files.count - 1))
        let (bytes, overflow) = sizePerFile.multipliedReportingOverflow(by: duplicateCount)
        return overflow ? Int64.max : bytes
    }
}

struct DuplicateScanProgress: Equatable, Sendable {
    let examinedFiles: Int
    let hashCandidates: Int
    let hashedFiles: Int
    let bytesRead: Int64
}

struct DuplicateScanResult: Equatable, Sendable {
    let groups: [DuplicateFileGroup]
    let examinedFiles: Int
    let hashedFiles: Int
    let unreadableFiles: Int
    let wasTruncated: Bool

    var duplicateFileCount: Int {
        groups.reduce(0) { $0 + $1.files.count }
    }

    var duplicateLogicalBytes: Int64 {
        groups.reduce(Int64(0)) { total, group in
            let (sum, overflow) = total.addingReportingOverflow(group.duplicateLogicalBytes)
            return overflow ? Int64.max : sum
        }
    }
}

enum DuplicateFileServiceError: Error, Equatable, LocalizedError {
    case notDirectory(URL)
    case unavailable(URL)

    var errorDescription: String? {
        switch self {
        case .notDirectory(let url): "The selected location is not a folder: \(url.path)"
        case .unavailable(let url): "The folder could not be scanned: \(url.path)"
        }
    }
}

/// Finds exact-content duplicates without following symbolic links or loading whole files into memory.
/// Same-inode hard links are excluded because they do not represent separate stored content.
struct DuplicateFileService: Sendable {
    static let maximumExaminedFiles = 100_000
    private static let readBufferSize = 1_048_576

    private struct Candidate: Sendable {
        let url: URL
        let size: Int64
        let identity: FileIdentity
        let modified: Date?
    }

    func scan(
        _ directory: URL,
        onProgress: @escaping @MainActor @Sendable (DuplicateScanProgress) -> Void = { _ in }
    ) async throws -> DuplicateScanResult {
        let worker = Task.detached(priority: .utility) {
            try await Self.perform(directory, onProgress: onProgress)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func perform(
        _ directory: URL,
        onProgress: @escaping @MainActor @Sendable (DuplicateScanProgress) -> Void
    ) async throws -> DuplicateScanResult {
        try Task.checkCancellation()
        var rootInfo = stat()
        let rootStatus = directory.path.withCString { lstat($0, &rootInfo) }
        guard rootStatus == 0 else { throw DuplicateFileServiceError.unavailable(directory) }
        guard rootInfo.st_mode & S_IFMT == S_IFDIR else {
            throw DuplicateFileServiceError.notDirectory(directory)
        }

        var candidatesBySize: [Int64: [Candidate]] = [:]
        var examinedFiles = 0
        var unreadableFiles = 0
        var wasTruncated = false
        let enumerationErrors = DuplicateScanErrorCounter()
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in
                enumerationErrors.increment()
                return true
            }
        ) else {
            throw DuplicateFileServiceError.unavailable(directory)
        }

        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            var info = stat()
            let result = url.path.withCString { lstat($0, &info) }
            guard result == 0 else {
                unreadableFiles += 1
                continue
            }
            let kind = info.st_mode & S_IFMT
            guard kind != S_IFLNK else {
                enumerator.skipDescendants()
                continue
            }
            guard kind == S_IFREG else { continue }

            guard examinedFiles < maximumExaminedFiles else {
                wasTruncated = true
                break
            }
            examinedFiles += 1
            let size = max(0, Int64(info.st_size))
            let modified = Date(
                timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
                    + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
            )
            candidatesBySize[size, default: []].append(Candidate(
                url: url,
                size: size,
                identity: Self.fileIdentity(from: info),
                modified: modified
            ))
            if examinedFiles.isMultiple(of: 512) {
                await onProgress(DuplicateScanProgress(
                    examinedFiles: examinedFiles,
                    hashCandidates: candidateCount(in: candidatesBySize),
                    hashedFiles: 0,
                    bytesRead: 0
                ))
            }
        }

        unreadableFiles += enumerationErrors.count
        let totalCandidates = candidateCount(in: candidatesBySize)
        await onProgress(DuplicateScanProgress(
            examinedFiles: examinedFiles,
            hashCandidates: totalCandidates,
            hashedFiles: 0,
            bytesRead: 0
        ))

        var filesByDigest: [String: [DuplicateFileCandidate]] = [:]
        var hashedFiles = 0
        var bytesRead: Int64 = 0

        for sizeCandidates in candidatesBySize.values where uniqueIdentityCount(sizeCandidates) > 1 {
            var seenIdentities = Set<String>()
            for candidate in sizeCandidates {
                try Task.checkCancellation()
                let identityKey = "\(candidate.identity.device):\(candidate.identity.inode)"
                guard seenIdentities.insert(identityKey).inserted else { continue }
                guard let result = try hash(candidate) else {
                    unreadableFiles += 1
                    continue
                }
                hashedFiles += 1
                let (nextBytesRead, overflow) = bytesRead.addingReportingOverflow(result.bytesRead)
                bytesRead = overflow ? Int64.max : nextBytesRead
                filesByDigest[result.digest, default: []].append(DuplicateFileCandidate(
                    url: candidate.url,
                    size: candidate.size,
                    modified: candidate.modified,
                    identity: result.identity
                ))
                if hashedFiles.isMultiple(of: 16) {
                    await onProgress(DuplicateScanProgress(
                        examinedFiles: examinedFiles,
                        hashCandidates: totalCandidates,
                        hashedFiles: hashedFiles,
                        bytesRead: bytesRead
                    ))
                }
            }
        }

        try Task.checkCancellation()
        let groups = filesByDigest.compactMap { digest, files -> DuplicateFileGroup? in
            guard files.count > 1, let size = files.first?.size else { return nil }
            return DuplicateFileGroup(
                digest: digest,
                sizePerFile: size,
                files: files.sorted {
                    $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
                }
            )
        }.sorted {
            if $0.duplicateLogicalBytes == $1.duplicateLogicalBytes {
                return ($0.files.first?.url.path ?? "").localizedStandardCompare(
                    $1.files.first?.url.path ?? ""
                ) == .orderedAscending
            }
            return $0.duplicateLogicalBytes > $1.duplicateLogicalBytes
        }
        await onProgress(DuplicateScanProgress(
            examinedFiles: examinedFiles,
            hashCandidates: totalCandidates,
            hashedFiles: hashedFiles,
            bytesRead: bytesRead
        ))
        return DuplicateScanResult(
            groups: groups,
            examinedFiles: examinedFiles,
            hashedFiles: hashedFiles,
            unreadableFiles: unreadableFiles,
            wasTruncated: wasTruncated
        )
    }

    private static func candidateCount(in values: [Int64: [Candidate]]) -> Int {
        values.values.reduce(0) { total, candidates in
            let uniqueCount = uniqueIdentityCount(candidates)
            return uniqueCount > 1 ? total + uniqueCount : total
        }
    }

    private static func uniqueIdentityCount(_ candidates: [Candidate]) -> Int {
        Set(candidates.map { "\($0.identity.device):\($0.identity.inode)" }).count
    }

    private static func hash(_ candidate: Candidate) throws -> DuplicateHashResult? {
        let descriptor = candidate.url.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var initial = stat()
        guard fstat(descriptor, &initial) == 0,
              initial.st_mode & S_IFMT == S_IFREG,
              fileIdentity(from: initial) == candidate.identity else {
            return nil
        }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: readBufferSize)
        var bytesRead: Int64 = 0
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { rawBuffer in
                Darwin.read(descriptor, rawBuffer.baseAddress, rawBuffer.count)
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
              fileIdentity(from: final) == candidate.identity,
              bytesRead == candidate.size else {
            return nil
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return DuplicateHashResult(digest: digest, bytesRead: bytesRead, identity: candidate.identity)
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

private final class DuplicateScanErrorCounter: @unchecked Sendable {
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
