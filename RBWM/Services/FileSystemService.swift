import Foundation
import os

/// Errors a user can see. Messages follow brief §15 (localized through String(localized:)).
enum FileSystemError: Error, Equatable, LocalizedError, Sendable {
    case permissionDenied(URL)
    case notFound(URL)
    case unreadable(URL)

    var errorDescription: String? { userMessage }

    var userMessage: String {
        switch self {
        case .permissionDenied:
            String(localized: "error.fs.permission",
                   defaultValue: "macOS denied access. Choose the folder in RBWM or enable Full Disk Access for Rama File Browser in System Settings > Privacy & Security.")
        case .notFound:
            String(localized: "error.fs.notFound",
                   defaultValue: "This item no longer exists. It may have been moved or deleted.")
        case .unreadable:
            String(localized: "error.fs.unreadable",
                   defaultValue: "This folder couldn't be read.")
        }
    }
}

/// Lists folders with URL resource keys (brief §8.1). Never runs on the main thread.
struct FileSystemService: FileAccessProvider {
    private static let logger = Logger(subsystem: "com.rama.rbwm", category: "FileSystem")

    static let keys: [URLResourceKey] = [
        .nameKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey,
        .fileSizeKey, .contentModificationDateKey, .creationDateKey,
        .contentTypeKey, .localizedTypeDescriptionKey
    ]

    func list(_ directory: URL, showHidden: Bool) async throws -> [FileItem] {
        var items: [FileItem] = []
        for try await batch in listBatches(directory, showHidden: showHidden) {
            items.append(contentsOf: batch)
        }
        return items
    }

    /// Streams direct children in bounded batches. Cancelling the consumer stops enumeration.
    func listBatches(
        _ directory: URL,
        showHidden: Bool,
        batchSize: Int = 512
    ) -> AsyncThrowingStream<[FileItem], Error> {
        let boundedBatchSize = max(1, batchSize)
        return AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .utility) {
                do {
                    try Self.enumerateDirectChildren(
                        of: directory,
                        showHidden: showHidden,
                        batchSize: boundedBatchSize
                    ) { batch in
                        _ = continuation.yield(batch)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    private static func enumerateDirectChildren(
        of directory: URL,
        showHidden: Bool,
        batchSize: Int,
        emit: ([FileItem]) -> Void
    ) throws {
        var rootEnumerationError: Error?
        let enumerator = try makeEnumerator(at: directory, showHidden: showHidden) {
            rootEnumerationError = $0
        }
        var batch: [FileItem] = []
        batch.reserveCapacity(batchSize)
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            enumerator.skipDescendants()
            do {
                batch.append(try FileItem(url: url))
            } catch {
                logger.debug("Skipped item that could not be read: \\(url.lastPathComponent, privacy: .private)")
            }
            if batch.count >= batchSize {
                emit(batch)
                batch.removeAll(keepingCapacity: true)
                try Task.checkCancellation()
            }
        }
        if !batch.isEmpty { emit(batch) }
        if let rootEnumerationError {
            throw map(rootEnumerationError, directory)
        }
    }

    private static func makeEnumerator(
        at directory: URL,
        showHidden: Bool,
        onRootError: @escaping (Error) -> Void
    ) throws -> FileManager.DirectoryEnumerator {
        let rootValues: URLResourceValues
        do {
            rootValues = try directory.resourceValues(forKeys: [.isDirectoryKey])
        } catch {
            throw map(error, directory)
        }
        guard rootValues.isDirectory == true else {
            throw FileSystemError.unreadable(directory)
        }
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: FileSystemService.keys,
            options: options,
            errorHandler: { failedURL, error in
                if failedURL.standardizedFileURL == directory.standardizedFileURL {
                    onRootError(error)
                    return false
                }
                return true
            }
        ) else {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            } catch {
                throw map(error, directory)
            }
            throw FileSystemError.unreadable(directory)
        }
        return enumerator
    }

    /// Converts a Foundation error into a user-facing category.
    static func map(_ error: Error, _ url: URL) -> FileSystemError {
        if let cocoa = error as? CocoaError {
            switch cocoa.code {
            case .fileReadNoPermission: return .permissionDenied(url)
            case .fileNoSuchFile, .fileReadNoSuchFile: return .notFound(url)
            default: break
            }
        }
        return .unreadable(url)
    }
}
