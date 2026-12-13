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
        .contentTypeKey, .localizedTypeDescriptionKey, .tagNamesKey
    ]

    func list(_ directory: URL, showHidden: Bool) async throws -> [FileItem] {
        let worker = Task.detached(priority: .utility) {
            let urls: [URL]
            do {
                urls = try FileManager.default.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: FileSystemService.keys,
                    options: showHidden ? [] : [.skipsHiddenFiles]
                )
            } catch {
                throw Self.map(error, directory)
            }

            // Build incrementally so a superseded directory load can stop promptly.
            var items: [FileItem] = []
            items.reserveCapacity(urls.count)
            for url in urls {
                try Task.checkCancellation()
                do {
                    items.append(try FileItem(url: url))
                } catch {
                    Self.logger.debug("Skipped item that could not be read: \(url.lastPathComponent, privacy: .private)")
                }
            }
            return items
        }

        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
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
