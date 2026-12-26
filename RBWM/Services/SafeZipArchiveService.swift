// swiftlint:disable function_body_length
import Darwin
import Foundation

struct ZipArchiveEntry: Equatable, Sendable {
    let path: String
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    let isDirectory: Bool
    let isSymbolicLink: Bool
    let isSpecialFile: Bool
}

struct ZipArchiveListing: Equatable, Sendable {
    let archiveURL: URL
    let entries: [ZipArchiveEntry]
    let compressedBytes: UInt64
    let uncompressedBytes: UInt64
    let archiveFileSize: Int64
    let archiveModifiedAt: Date
    let archiveDevice: UInt64
    let archiveInode: UInt64
}

enum ZipArchiveError: LocalizedError, Equatable {
    case notZip
    case unsupportedZip64
    case invalidRecord
    case unsafeEntryPath(String)
    case symbolicLinkNotAllowed(String)
    case specialFileNotAllowed(String)
    case duplicatePath(String)
    case encryptedEntry(String)
    case unsupportedCompression(String)
    case resourceLimit(String)
    case destinationExists(URL)
    case invalidDestination(URL)
    case extractionFailed(String)
    case changedDuringExtraction

    var errorDescription: String? {
        switch self {
        case .notZip:
            "The selected file is not a supported ZIP archive."
        case .unsupportedZip64:
            "ZIP64 archives are not supported by the bounded archive inspector."
        case .invalidRecord:
            "The ZIP archive has an invalid or incomplete directory record."
        case .unsafeEntryPath(let path):
            "The archive contains an unsafe entry path: \(path)"
        case .symbolicLinkNotAllowed(let path):
            "The archive contains a symbolic link that cannot be extracted safely: \(path)"
        case .specialFileNotAllowed(let path):
            "The archive contains a special filesystem entry that is not supported: \(path)"
        case .duplicatePath(let path):
            "The archive contains duplicate or colliding paths: \(path)"
        case .encryptedEntry(let path):
            "The archive contains an encrypted entry: \(path)"
        case .unsupportedCompression(let path):
            "The archive uses an unsupported compression method for: \(path)"
        case .resourceLimit(let reason):
            "The archive exceeds a safety limit: \(reason)"
        case .destinationExists(let url):
            "The extraction destination already exists: \(url.path)"
        case .invalidDestination(let url):
            "Choose an existing parent folder and a new destination name: \(url.path)"
        case .extractionFailed(let details):
            "ZIP extraction failed: \(details)"
        case .changedDuringExtraction:
            "The archive changed after it was inspected. Inspect it again before extraction."
        }
    }
}

/// Inspects ZIP central-directory metadata before extraction. Extraction occurs in a private staging
/// directory and is committed with a same-volume rename only after a post-extraction validation.
struct SafeZipArchiveService: Sendable {
    static let maximumEntryCount = 100_000
    static let maximumEntryBytes: UInt64 = 1_073_741_824
    static let maximumTotalBytes: UInt64 = 4_294_967_296
    static let maximumArchiveBytes: UInt64 = 4_294_967_296
    static let maximumCompressionRatio: UInt64 = 1_000
    private static let maximumDirectoryBytes = 64 * 1024 * 1024
    private static let maximumZipCommentBytes = 65_535

    func list(_ archiveURL: URL) async throws -> ZipArchiveListing {
        let worker = Task.detached(priority: .utility) {
            try Self.inspect(archiveURL)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// The destination must not exist. Symbolic links and special filesystem entries are rejected.
    func extract(
        _ archiveURL: URL,
        to destination: URL
    ) async throws -> URL {
        let listing = try await list(archiveURL)
        let controller = ZipExtractionProcessController()
        let worker = Task.detached(priority: .userInitiated) {
            try Self.extractValidated(listing, to: destination, controller: controller)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            controller.cancel()
            worker.cancel()
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func validate(_ entries: [ZipArchiveEntry]) throws {
        guard entries.count <= maximumEntryCount else {
            throw ZipArchiveError.resourceLimit("more than \(maximumEntryCount.formatted()) entries")
        }

        var canonicalPaths: [String: Bool] = [:]
        var total: UInt64 = 0
        var files: Set<String> = []

        for entry in entries {
            try Task.checkCancellation()
            let canonical = try canonicalPath(entry.path)
            if entry.isSymbolicLink { throw ZipArchiveError.symbolicLinkNotAllowed(entry.path) }
            if entry.isSpecialFile { throw ZipArchiveError.specialFileNotAllowed(entry.path) }
            guard canonicalPaths[canonical] == nil else {
                throw ZipArchiveError.duplicatePath(entry.path)
            }

            let components = canonical.split(separator: "/").map(String.init)
            if components.count > 1 {
                for end in 1..<components.count {
                    let parent = components.prefix(end).joined(separator: "/")
                    if files.contains(parent) {
                        throw ZipArchiveError.duplicatePath(entry.path)
                    }
                }
            }
            if !entry.isDirectory {
                let prefix = canonical + "/"
                if canonicalPaths.keys.contains(where: { $0.hasPrefix(prefix) }) {
                    throw ZipArchiveError.duplicatePath(entry.path)
                }
                files.insert(canonical)
            }

            if entry.uncompressedSize > maximumEntryBytes {
                throw ZipArchiveError.resourceLimit("entry \(entry.path) is larger than 1 GiB")
            }
            let (updated, overflow) = total.addingReportingOverflow(entry.uncompressedSize)
            guard !overflow, updated <= maximumTotalBytes else {
                throw ZipArchiveError.resourceLimit("total expanded size is larger than 4 GiB")
            }
            total = updated

            if !entry.isDirectory, entry.uncompressedSize > 0 {
                let compressed = max(entry.compressedSize, 1)
                let ratioLimit = compressed.multipliedReportingOverflow(by: maximumCompressionRatio)
                if ratioLimit.overflow || entry.uncompressedSize > ratioLimit.partialValue {
                    throw ZipArchiveError.resourceLimit("entry \(entry.path) has an excessive compression ratio")
                }
            }
            canonicalPaths[canonical] = entry.isDirectory
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func inspect(_ archiveURL: URL) throws -> ZipArchiveListing {
        try Task.checkCancellation()
        let descriptor = archiveURL.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw ZipArchiveError.notZip }
        var archiveMetadata = stat()
        guard fstat(descriptor, &archiveMetadata) == 0,
              archiveMetadata.st_mode & S_IFMT == S_IFREG else {
            Darwin.close(descriptor)
            throw ZipArchiveError.notZip
        }
        let archiveSize = UInt64(max(0, archiveMetadata.st_size))
        guard archiveSize >= 22, archiveSize <= maximumArchiveBytes else {
            Darwin.close(descriptor)
            throw ZipArchiveError.resourceLimit("archive file is larger than 4 GiB")
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        let tailLength = min(archiveSize, UInt64(22 + maximumZipCommentBytes))
        let tailOffset = archiveSize - tailLength
        try handle.seek(toOffset: tailOffset)
        let tail = try handle.read(upToCount: Int(tailLength)) ?? Data()
        guard let eocdIndex = findEndOfCentralDirectory(in: tail) else {
            throw ZipArchiveError.notZip
        }

        let diskNumber = try readUInt16(tail, eocdIndex + 4)
        let directoryDisk = try readUInt16(tail, eocdIndex + 6)
        let entriesOnDisk = try readUInt16(tail, eocdIndex + 8)
        let entryCount = try readUInt16(tail, eocdIndex + 10)
        let directorySize = try readUInt32(tail, eocdIndex + 12)
        let directoryOffset = try readUInt32(tail, eocdIndex + 16)
        guard diskNumber == 0, directoryDisk == 0, entriesOnDisk == entryCount else {
            throw ZipArchiveError.invalidRecord
        }
        guard entryCount != UInt16.max,
              directorySize != UInt32.max,
              directoryOffset != UInt32.max else {
            throw ZipArchiveError.unsupportedZip64
        }
        guard Int(entryCount) <= maximumEntryCount,
              UInt64(directorySize) <= UInt64(maximumDirectoryBytes) else {
            throw ZipArchiveError.resourceLimit("central directory is too large")
        }
        let directoryEnd = UInt64(directoryOffset) + UInt64(directorySize)
        guard directoryEnd <= tailOffset + UInt64(eocdIndex) else {
            throw ZipArchiveError.invalidRecord
        }

        try Task.checkCancellation()
        try handle.seek(toOffset: UInt64(directoryOffset))
        let directory = try handle.read(upToCount: Int(directorySize)) ?? Data()
        guard directory.count == Int(directorySize) else { throw ZipArchiveError.invalidRecord }

        var entries: [ZipArchiveEntry] = []
        entries.reserveCapacity(Int(entryCount))
        var compressedTotal: UInt64 = 0
        var uncompressedTotal: UInt64 = 0
        var cursor = 0

        for _ in 0..<entryCount {
            try Task.checkCancellation()
            guard cursor + 46 <= directory.count,
                  try readUInt32(directory, cursor) == 0x02014B50 else {
                throw ZipArchiveError.invalidRecord
            }

            let flags = try readUInt16(directory, cursor + 8)
            let method = try readUInt16(directory, cursor + 10)
            let compressedSize = UInt64(try readUInt32(directory, cursor + 20))
            let uncompressedSize = UInt64(try readUInt32(directory, cursor + 24))
            let nameLength = Int(try readUInt16(directory, cursor + 28))
            let extraLength = Int(try readUInt16(directory, cursor + 30))
            let commentLength = Int(try readUInt16(directory, cursor + 32))
            let externalAttributes = try readUInt32(directory, cursor + 38)
            let localHeaderOffset = UInt64(try readUInt32(directory, cursor + 42))

            guard compressedSize != UInt64(UInt32.max),
                  uncompressedSize != UInt64(UInt32.max),
                  localHeaderOffset != UInt64(UInt32.max) else {
                throw ZipArchiveError.unsupportedZip64
            }
            guard flags & 0x0001 == 0 else { throw ZipArchiveError.encryptedEntry("unknown entry") }
            guard method == 0 || method == 8 else {
                throw ZipArchiveError.unsupportedCompression("unknown entry")
            }
            let recordEnd = cursor + 46 + nameLength + extraLength + commentLength
            guard recordEnd <= directory.count, nameLength > 0 else {
                throw ZipArchiveError.invalidRecord
            }
            let nameData = directory.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            guard let path = String(data: nameData, encoding: .utf8) else {
                throw ZipArchiveError.invalidRecord
            }

            let unixMode = UInt16((externalAttributes >> 16) & 0xFFFF)
            let fileType = unixMode & 0xF000
            let isSymlink = fileType == 0xA000
            let isSpecial = fileType != 0 && fileType != 0x8000 && fileType != 0x4000 && !isSymlink
            let isDirectory = path.hasSuffix("/") || fileType == 0x4000
            let entry = ZipArchiveEntry(
                path: path,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                isDirectory: isDirectory,
                isSymbolicLink: isSymlink,
                isSpecialFile: isSpecial
            )
            entries.append(entry)

            try validateLocalHeader(
                in: handle,
                archiveSize: archiveSize,
                centralDirectoryOffset: UInt64(directoryOffset),
                offset: localHeaderOffset,
                nameData: nameData,
                expectedFlags: flags,
                expectedMethod: method,
                compressedSize: compressedSize
            )
            compressedTotal += compressedSize
            uncompressedTotal += uncompressedSize
            cursor = recordEnd
        }

        guard cursor == directory.count else { throw ZipArchiveError.invalidRecord }
        try validate(entries)
        return ZipArchiveListing(
            archiveURL: archiveURL,
            entries: entries,
            compressedBytes: compressedTotal,
            uncompressedBytes: uncompressedTotal,
            archiveFileSize: Int64(archiveSize),
            archiveModifiedAt: Date(
                timeIntervalSince1970: TimeInterval(archiveMetadata.st_mtimespec.tv_sec)
                    + TimeInterval(archiveMetadata.st_mtimespec.tv_nsec) / 1_000_000_000
            ),
            archiveDevice: UInt64(archiveMetadata.st_dev),
            archiveInode: UInt64(archiveMetadata.st_ino)
        )
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        for offset in stride(from: data.count - 22, through: 0, by: -1) {
            guard (try? readUInt32(data, offset)) == 0x06054B50,
                  let commentLength = try? readUInt16(data, offset + 20),
                  offset + 22 + Int(commentLength) == data.count else { continue }
            return offset
        }
        return nil
    }

    // swiftlint:disable:next function_parameter_count
    private static func validateLocalHeader(
        in handle: FileHandle,
        archiveSize: UInt64,
        centralDirectoryOffset: UInt64,
        offset: UInt64,
        nameData: Data,
        expectedFlags: UInt16,
        expectedMethod: UInt16,
        compressedSize: UInt64
    ) throws {
        guard offset + 30 <= centralDirectoryOffset else { throw ZipArchiveError.invalidRecord }
        try handle.seek(toOffset: offset)
        let header = try handle.read(upToCount: 30) ?? Data()
        guard header.count == 30,
              try readUInt32(header, 0) == 0x04034B50 else {
            throw ZipArchiveError.invalidRecord
        }
        let flags = try readUInt16(header, 6)
        let method = try readUInt16(header, 8)
        let nameLength = Int(try readUInt16(header, 26))
        let extraLength = Int(try readUInt16(header, 28))
        guard flags == expectedFlags, flags & 0x0001 == 0, method == expectedMethod,
              nameLength == nameData.count,
              offset + 30 + UInt64(nameLength + extraLength) <= centralDirectoryOffset else {
            throw ZipArchiveError.invalidRecord
        }
        let localName = try handle.read(upToCount: nameLength) ?? Data()
        guard localName == nameData else { throw ZipArchiveError.invalidRecord }
        let dataStart = offset + 30 + UInt64(nameLength + extraLength)
        let dataEnd = dataStart.addingReportingOverflow(compressedSize)
        guard !dataEnd.overflow,
              dataEnd.partialValue <= archiveSize,
              dataEnd.partialValue <= centralDirectoryOffset else {
            throw ZipArchiveError.invalidRecord
        }
    }

    private static func canonicalPath(_ path: String) throws -> String {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("\\"),
              !path.contains("\\"),
              !path.contains("\0"),
              !path.hasPrefix("~"),
              !path.contains(":") else {
            throw ZipArchiveError.unsafeEntryPath(path)
        }
        let isDirectory = path.hasSuffix("/")
        var components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if isDirectory { components.removeLast() }
        guard !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ZipArchiveError.unsafeEntryPath(path)
        }
        return components
            .joined(separator: "/")
            .precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func readUInt16(_ data: Data, _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { throw ZipArchiveError.invalidRecord }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw ZipArchiveError.invalidRecord }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    // swiftlint:disable:next function_body_length
    private static func extractValidated(
        _ listing: ZipArchiveListing,
        to destination: URL,
        controller: ZipExtractionProcessController
    ) throws -> URL {
        try Task.checkCancellation()
        let parent = destination.deletingLastPathComponent()
        var parentMetadata = stat()
        let parentStatus = parent.path.withCString { stat($0, &parentMetadata) }
        guard parentStatus == 0, parentMetadata.st_mode & S_IFMT == S_IFDIR else {
            throw ZipArchiveError.invalidDestination(parent)
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw ZipArchiveError.destinationExists(destination)
        }

        let staging = parent.appendingPathComponent(
            ".rbwm-extract-\\(UUID().uuidString)",
            isDirectory: true
        )
        let contents = staging.appendingPathComponent("contents", isDirectory: true)
        let archiveCopy = staging.appendingPathComponent("source.zip")
        do {
            try FileManager.default.createDirectory(
                at: staging,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.createDirectory(
                at: contents,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            // Copy from one no-follow file descriptor, then extract the verified copy. This closes
            // the path replacement race between archive inspection and the unzip process.
            try copyVerifiedArchive(listing, to: archiveCopy)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-qq", "-o", archiveCopy.path, "-d", contents.path]
            let errors = Pipe()
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            try controller.attach(process)
            let errorData = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            controller.detach(process)
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                let message = String(data: Data(errorData.suffix(4_096)), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "unzip returned an error."
                throw ZipArchiveError.extractionFailed(message)
            }
            try validateExtractedTree(contents, listing: listing)
            try FileOperations.moveWithoutReplacing(contents, to: destination)
            try? FileManager.default.removeItem(at: staging)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: staging)
            if error is CancellationError { throw error }
            if let archiveError = error as? ZipArchiveError { throw archiveError }
            throw ZipArchiveError.extractionFailed(error.localizedDescription)
        }
    }

    // swiftlint:disable:next function_body_length
    private static func copyVerifiedArchive(
        _ listing: ZipArchiveListing,
        to destination: URL
    ) throws {
        let source = listing.archiveURL.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard source >= 0 else { throw ZipArchiveError.changedDuringExtraction }
        defer { Darwin.close(source) }

        var before = stat()
        guard fstat(source, &before) == 0,
              before.st_mode & S_IFMT == S_IFREG,
              Int64(before.st_size) == listing.archiveFileSize,
              UInt64(before.st_dev) == listing.archiveDevice,
              UInt64(before.st_ino) == listing.archiveInode,
              Self.modificationDate(before) == listing.archiveModifiedAt else {
            throw ZipArchiveError.changedDuringExtraction
        }

        let target = destination.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode_t(0o600))
        }
        guard target >= 0 else { throw ZipArchiveError.extractionFailed("the staging archive copy could not be created") }
        defer { Darwin.close(target) }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var copied: Int64 = 0
        while true {
            try Task.checkCancellation()
            let amount = buffer.withUnsafeMutableBytes {
                Darwin.read(source, $0.baseAddress, $0.count)
            }
            guard amount >= 0 else {
                throw ZipArchiveError.extractionFailed("the inspected archive could not be read")
            }
            if amount == 0 { break }

            var written = 0
            while written < amount {
                let result = buffer.withUnsafeBytes {
                    Darwin.write(target, $0.baseAddress?.advanced(by: written), amount - written)
                }
                guard result > 0 else {
                    throw ZipArchiveError.extractionFailed("the verified archive copy could not be written")
                }
                written += result
            }
            copied += Int64(amount)
        }

        var after = stat()
        guard fstat(source, &after) == 0,
              copied == listing.archiveFileSize,
              Int64(after.st_size) == listing.archiveFileSize,
              UInt64(after.st_dev) == listing.archiveDevice,
              UInt64(after.st_ino) == listing.archiveInode,
              Self.modificationDate(after) == listing.archiveModifiedAt else {
            throw ZipArchiveError.changedDuringExtraction
        }
    }

    private static func modificationDate(_ metadata: stat) -> Date {
        Date(
            timeIntervalSince1970: TimeInterval(metadata.st_mtimespec.tv_sec)
                + TimeInterval(metadata.st_mtimespec.tv_nsec) / 1_000_000_000
        )
    }

    // swiftlint:disable:next function_body_length
    private static func validateExtractedTree(_ root: URL, listing: ZipArchiveListing) throws {
        var expectedFiles: [String: UInt64] = [:]
        var expectedDirectories = Set<String>()

        for entry in listing.entries {
            let path = try canonicalPath(entry.path)
            if entry.isDirectory {
                expectedDirectories.insert(path)
            } else {
                expectedFiles[path] = entry.uncompressedSize
            }

            let components = path.split(separator: "/").map(String.init)
            if components.count > 1 {
                for end in 1..<components.count {
                    expectedDirectories.insert(components.prefix(end).joined(separator: "/"))
                }
            }
        }

        let rootPath = root.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        ) else {
            throw ZipArchiveError.extractionFailed("the staging directory could not be checked")
        }

        var actualFiles: [String: UInt64] = [:]
        var actualDirectories = Set<String>()
        var actualBytes: UInt64 = 0

        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let fullPath = url.standardizedFileURL.path
            guard fullPath.hasPrefix(prefix) else {
                throw ZipArchiveError.unsafeEntryPath(url.path)
            }
            let relativePath = String(fullPath.dropFirst(prefix.count))
            let values = try url.resourceValues(
                forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
            )
            guard values.isSymbolicLink != true else {
                throw ZipArchiveError.symbolicLinkNotAllowed(url.path)
            }

            if values.isRegularFile == true {
                let canonical = try canonicalPath(relativePath)
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
                guard expectedFiles[canonical] == size,
                      actualFiles[canonical] == nil else {
                    throw ZipArchiveError.extractionFailed(
                        "the extracted file path or byte count did not match the inspected archive: \(relativePath)"
                    )
                }
                actualFiles[canonical] = size
                let (sum, overflow) = actualBytes.addingReportingOverflow(size)
                guard !overflow, sum <= maximumTotalBytes else {
                    throw ZipArchiveError.resourceLimit("extracted data is larger than 4 GiB")
                }
                actualBytes = sum
            } else if values.isDirectory == true {
                let canonical = try canonicalPath(relativePath + "/")
                guard expectedDirectories.contains(canonical),
                      actualDirectories.insert(canonical).inserted else {
                    throw ZipArchiveError.extractionFailed(
                        "the extracted directory path did not match the inspected archive: \(relativePath)"
                    )
                }
            } else {
                throw ZipArchiveError.specialFileNotAllowed(url.path)
            }
        }

        guard actualFiles == expectedFiles,
              actualDirectories == expectedDirectories,
              actualBytes == listing.uncompressedBytes else {
            throw ZipArchiveError.extractionFailed(
                "the extracted tree did not exactly match the inspected archive entries"
            )
        }
    }
}

private final class ZipExtractionProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func attach(_ process: Process) throws {
        lock.lock()
        guard !cancelled else {
            lock.unlock()
            throw CancellationError()
        }
        self.process = process
        do {
            try process.run()
            lock.unlock()
        } catch {
            self.process = nil
            lock.unlock()
            throw error
        }
    }

    func detach(_ process: Process) {
        lock.lock()
        if self.process === process { self.process = nil }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = process
        lock.unlock()
        if active?.isRunning == true { active?.terminate() }
    }
}
