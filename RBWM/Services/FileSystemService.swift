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
        .fileSizeKey, .contentModificationDateKey,
        .contentTypeKey, .localizedTypeDescriptionKey, .tagNamesKey
    ]
    static let resourceKeys = Set(keys)

    func list(_ directory: URL, showHidden: Bool) async throws -> [FileItem] {
        let worker = Task.detached(priority: .utility) {
            try Self.enumerateDirectChildren(of: directory, showHidden: showHidden)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Streams direct children in bounded batches. Awaiting each callback prevents the filesystem
    /// worker from getting ahead of the active-tab consumer while the UI publishes partial results.
    func listBatches(
        _ directory: URL,
        showHidden: Bool,
        batchSize: Int = 512,
        onBatch: @escaping @MainActor @Sendable ([FileItem]) async throws -> Void
    ) async throws {
        let worker = Task.detached(priority: .utility) {
            try await Self.enumerateDirectChildrenInBatches(
                of: directory,
                showHidden: showHidden,
                batchSize: max(1, batchSize)
            ) { batch in
                try await onBatch(batch)
            }
        }
        try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func enumerateDirectChildren(of directory: URL, showHidden: Bool) throws -> [FileItem] {
        var rootEnumerationError: Error?
        let enumerator = try makeEnumerator(at: directory, showHidden: showHidden) {
            rootEnumerationError = $0
        }
        var items: [FileItem] = []
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            enumerator.skipDescendants()
            do {
                items.append(try FileItem(url: url))
            } catch {
                logger.debug("Skipped item that could not be read: \(url.lastPathComponent, privacy: .private)")
            }
        }
        if let rootEnumerationError {
            throw map(rootEnumerationError, directory)
        }
        return items
    }

    private static func enumerateDirectChildrenInBatches(
        of directory: URL,
        showHidden: Bool,
        batchSize: Int,
        emit: @Sendable ([FileItem]) async throws -> Void
    ) async throws {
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
                logger.debug("Skipped item that could not be read: \(url.lastPathComponent, privacy: .private)")
            }
            if batch.count >= batchSize {
                try await emit(batch)
                batch.removeAll(keepingCapacity: true)
                try Task.checkCancellation()
            }
        }
        if !batch.isEmpty { try await emit(batch) }
        if let rootEnumerationError {
            throw map(rootEnumerationError, directory)
        }
    }

    static func makeEnumerator(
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
