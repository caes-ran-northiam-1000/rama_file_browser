import Darwin
import Foundation

struct LargeTextFileIndex: Equatable, Sendable {
    let fileSize: Int64
    let modificationTime: Date
    let device: UInt64
    let inode: UInt64
    let lineCount: Int
    /// Sparse offsets for lines 1, 513, 1025, and so on.
    let lineOffsets: [UInt64]
}

struct LargeTextFilePage: Equatable, Sendable {
    let firstLine: Int
    let lines: [String]
    let truncatedLineCount: Int
    let hasMore: Bool
    var nextStartLine: Int { firstLine + lines.count }
}

enum LargeTextFileError: LocalizedError, Equatable {
    case unavailable(URL)
    case notRegularFile
    case binary
    case unsupportedEncoding
    case changedDuringRead

    var errorDescription: String? {
        switch self {
        case .unavailable(let url): "The file could not be opened: \(url.path)"
        case .notRegularFile: "Large-file preview supports regular files only."
        case .binary: "This file contains binary data and cannot be shown as text."
        case .unsupportedEncoding: "This file is not valid UTF-8 text. Open it with an application that supports its encoding."
        case .changedDuringRead: "The file changed while it was being indexed. Reload the preview."
        }
    }
}

/// Sparse indexing and bounded page reads for explicitly requested large-text previews.
struct LargeTextFileService: Sendable {
    static let previewThreshold: Int64 = 2 * 1024 * 1024
    static let maximumLinesPerPage = 200
    static let maximumLineBytes = 64 * 1024
    private static let indexStride = 512
    private static let readChunkSize = 64 * 1024

    func makeIndex(for url: URL) async throws -> LargeTextFileIndex {
        let worker = Task.detached(priority: .utility) { try Self.buildIndex(for: url) }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    func readPage(
        from url: URL,
        index: LargeTextFileIndex,
        startingAt requestedLine: Int,
        count requestedCount: Int = Self.maximumLinesPerPage
    ) async throws -> LargeTextFilePage {
        let worker = Task.detached(priority: .utility) {
            try Self.read(from: url, index: index, startingAt: requestedLine, count: requestedCount)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func openRegularFile(_ url: URL) throws -> (descriptor: Int32, metadata: stat) {
        let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else { throw LargeTextFileError.unavailable(url) }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else {
            Darwin.close(descriptor)
            throw LargeTextFileError.unavailable(url)
        }
        guard metadata.st_mode & S_IFMT == S_IFREG else {
            Darwin.close(descriptor)
            throw LargeTextFileError.notRegularFile
        }
        return (descriptor, metadata)
    }

    private static func modificationDate(_ metadata: stat) -> Date {
        Date(
            timeIntervalSince1970: TimeInterval(metadata.st_mtimespec.tv_sec)
                + TimeInterval(metadata.st_mtimespec.tv_nsec) / 1_000_000_000
        )
    }

    private static func buildIndex(for url: URL) throws -> LargeTextFileIndex {
        try Task.checkCancellation()
        let opened = try openRegularFile(url)
        defer { Darwin.close(opened.descriptor) }

        let size = max(0, Int64(opened.metadata.st_size))
        var offsets: [UInt64] = [0]
        var lineNumber = 1
        var absoluteOffset: UInt64 = 0
        var lastByte: UInt8?
        var buffer = [UInt8](repeating: 0, count: readChunkSize)

        while true {
            try Task.checkCancellation()
            let amount = buffer.withUnsafeMutableBytes {
                Darwin.read(opened.descriptor, $0.baseAddress, $0.count)
            }
            guard amount >= 0 else { throw LargeTextFileError.unavailable(url) }
            if amount == 0 { break }
            for byte in buffer.prefix(amount) {
                absoluteOffset += 1
                lastByte = byte
                if byte == 0, absoluteOffset <= 65_536 { throw LargeTextFileError.binary }
                if byte == 0x0A {
                    lineNumber += 1
                    if (lineNumber - 1).isMultiple(of: indexStride) { offsets.append(absoluteOffset) }
                }
            }
        }

        let lineCount: Int
        if size == 0 {
            lineCount = 0
        } else {
            lineCount = max(0, lineNumber - (lastByte == 0x0A ? 1 : 0))
        }
        return LargeTextFileIndex(
            fileSize: size,
            modificationTime: modificationDate(opened.metadata),
            device: UInt64(opened.metadata.st_dev),
            inode: UInt64(opened.metadata.st_ino),
            lineCount: lineCount,
            lineOffsets: offsets
        )
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func read(
        from url: URL,
        index: LargeTextFileIndex,
        startingAt requestedLine: Int,
        count requestedCount: Int
    ) throws -> LargeTextFilePage {
        try Task.checkCancellation()
        guard index.lineCount > 0 else {
            return LargeTextFilePage(firstLine: 1, lines: [], truncatedLineCount: 0, hasMore: false)
        }
        let startLine = min(max(1, requestedLine), index.lineCount)
        let lineLimit = min(max(1, requestedCount), maximumLinesPerPage)
        let sparseIndex = min((startLine - 1) / indexStride, index.lineOffsets.count - 1)
        let baseLine = sparseIndex * indexStride + 1
        let startOffset = index.lineOffsets[sparseIndex]

        let opened = try openRegularFile(url)
        defer { Darwin.close(opened.descriptor) }
        guard Int64(opened.metadata.st_size) == index.fileSize,
              modificationDate(opened.metadata) == index.modificationTime,
              UInt64(opened.metadata.st_dev) == index.device,
              UInt64(opened.metadata.st_ino) == index.inode else {
            throw LargeTextFileError.changedDuringRead
        }
        guard lseek(opened.descriptor, off_t(startOffset), SEEK_SET) >= 0 else {
            throw LargeTextFileError.unavailable(url)
        }

        var linesToSkip = startLine - baseLine
        var lines: [String] = []
        var lineBuffer = Data()
        var lineWasTruncated = false
        var truncatedCount = 0
        var buffer = [UInt8](repeating: 0, count: readChunkSize)
        var reachedLimit = false

        while !reachedLimit {
            try Task.checkCancellation()
            let amount = buffer.withUnsafeMutableBytes {
                Darwin.read(opened.descriptor, $0.baseAddress, $0.count)
            }
            guard amount >= 0 else { throw LargeTextFileError.unavailable(url) }
            if amount == 0 { break }
            for byte in buffer.prefix(amount) {
                if byte == 0 { throw LargeTextFileError.binary }
                if byte == 0x0A {
                    if linesToSkip > 0 {
                        linesToSkip -= 1
                    } else if lines.count < lineLimit {
                        lines.append(try decodeLine(lineBuffer, wasTruncated: lineWasTruncated))
                        if lineWasTruncated { truncatedCount += 1 }
                    }
                    lineBuffer.removeAll(keepingCapacity: true)
                    lineWasTruncated = false
                    if lines.count >= lineLimit {
                        reachedLimit = true
                        break
                    }
                } else if linesToSkip == 0 {
                    if lineBuffer.count < maximumLineBytes {
                        lineBuffer.append(byte)
                    } else {
                        lineWasTruncated = true
                    }
                }
            }
        }
        if !reachedLimit, lines.count < lineLimit, !lineBuffer.isEmpty || lineWasTruncated {
            lines.append(try decodeLine(lineBuffer, wasTruncated: lineWasTruncated))
            if lineWasTruncated { truncatedCount += 1 }
        }
        return LargeTextFilePage(
            firstLine: startLine,
            lines: lines,
            truncatedLineCount: truncatedCount,
            hasMore: startLine + lines.count <= index.lineCount
        )
    }

    private static func decodeLine(_ data: Data, wasTruncated: Bool) throws -> String {
        var bytes = data
        if bytes.last == 0x0D { bytes.removeLast() }
        if wasTruncated {
            // A bounded line buffer can end inside a multi-byte UTF-8 scalar. Drop only
            // the incomplete trailing scalar; invalid bytes earlier in the visible prefix
            // still fail the strict UTF-8 check below.
            for _ in 0..<4 {
                if let value = String(data: bytes, encoding: .utf8) {
                    return value + "  … [line truncated]"
                }
                if !bytes.isEmpty { bytes.removeLast() }
            }
            throw LargeTextFileError.unsupportedEncoding
        }
        guard let value = String(data: bytes, encoding: .utf8) else {
            throw LargeTextFileError.unsupportedEncoding
        }
        return value
    }
}
