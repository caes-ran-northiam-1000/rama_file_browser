import Darwin
import Foundation

enum FileOperationError: Error, Equatable, LocalizedError, Sendable {
    case nameInUse(String)
    case failed(String)
    case invalidTransfer
    /// The copy succeeded, but the original could not be trashed. Both copies now exist (brief §8.6).
    case copiedButOriginalKept(String)

    var errorDescription: String? {
        switch self {
        case .nameInUse(let name): return "An item named \(name) already exists in this folder."
        case .failed(let message): return message
        case .invalidTransfer: return "A folder cannot be moved into itself or one of its own subfolders."
        case .copiedButOriginalKept(let name):
            return "\(name) was copied, but macOS could not move the original to the Bin. Both copies were kept."
        }
    }
}

/// File operations (brief §8.6), including reversible operations for the native UndoManager.
struct FileOperations: Sendable {

    /// Renames an item in place. Never overwrites.
    func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName != ".", trimmedName != "..", !trimmedName.contains("/") else {
            throw FileOperationError.failed("Enter a valid item name.")
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(trimmedName)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw FileOperationError.nameInUse(newName)
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
    }

    /// Creates a folder without replacing an existing item.
    func createFolder(named name: String, in parent: URL) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/") else {
            throw FileOperationError.failed("Enter a valid folder name.")
        }
        let destination = parent.appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw FileOperationError.nameInUse(trimmed)
        }
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            return destination
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
    }

    /// Creates an empty file without replacing an existing item.
    func createFile(named name: String, in parent: URL) throws -> URL {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw FileOperationError.failed("Enter a valid file name.")
        }
        let destination = parent.appendingPathComponent(trimmed)
        let descriptor = destination.path.withCString { path in
            Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o666))
        }
        guard descriptor >= 0 else {
            if errno == EEXIST {
                throw FileOperationError.nameInUse(trimmed)
            }
            throw FileOperationError.failed(String(cString: strerror(errno)))
        }
        guard Darwin.close(descriptor) == 0 else {
            let message = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: destination)
            throw FileOperationError.failed(message)
        }
        return destination
    }

    /// Duplicates a file or folder beside its source, preserving the extension.
    func duplicate(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let baseName = url.deletingPathExtension().lastPathComponent
        let extensionName = url.pathExtension
        let proposed = extensionName.isEmpty ? "\(baseName) copy" : "\(baseName) copy.\(extensionName)"
        let name = uniqueName(proposed, existing: existing)
        let destination = parent.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
    }

    /// Compresses one file or folder beside its source without replacing an archive.
    func compress(_ url: URL) throws -> URL {
        let parent = url.deletingLastPathComponent()
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let baseName = isDirectory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let archiveName = uniqueName("\(baseName).zip", existing: existing)
        let destination = parent.appendingPathComponent(archiveName)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc"]
            + (isDirectory ? ["--keepParent"] : [])
            + [url.path, destination.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }

        // Read until ditto closes the pipe; waiting first can deadlock if stderr fills it.
        let details = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: destination)
            let message = String(data: details, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw FileOperationError.failed(message.flatMap { $0.isEmpty ? nil : $0 } ?? "The archive could not be created.")
        }
        return destination
    }

    /// Moves to the Bin, never removeItem (brief §8.6). Returns the Bin location for undo.
    func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        return resulting as URL?
    }

    /// Moves or copies into a folder. Same volume: move. Any other case copies, and the
    /// original is trashed only after the copy succeeds. Name collisions get a unique name.
    func transfer(_ url: URL, into folder: URL, copy: Bool) throws -> URL {
        try Self.validateTransfer(url, into: folder)
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let name = uniqueName(url.lastPathComponent, existing: existing)
        let destination = folder.appendingPathComponent(name)
        let sameVolume = try Self.isSameVolume(url, folder)

        do {
            if copy || !sameVolume {
                try FileManager.default.copyItem(at: url, to: destination)
            } else {
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            }
        } catch {
            throw FileOperationError.failed(url.lastPathComponent)
        }

        if copy { return destination }

        do {
            _ = try trash(url)
        } catch {
            throw FileOperationError.copiedButOriginalKept(url.lastPathComponent)
        }
        return destination
    }

    /// True only when both volume identifiers are known and equal. Unknown counts as different,
    /// so the source is never removed on a guess (brief §8.6).
    private static func validateTransfer(_ sourceURL: URL, into destinationFolder: URL) throws {
        var destinationIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: destinationFolder.path, isDirectory: &destinationIsDirectory),
              destinationIsDirectory.boolValue else {
            throw FileOperationError.invalidTransfer
        }

        // Resolve aliases before checking ancestry. Lexical prefixes miss symlink destinations.
        let sourcePath = sourceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let destinationPath = destinationFolder.resolvingSymlinksInPath().standardizedFileURL.path
        guard sourcePath != destinationPath else { throw FileOperationError.invalidTransfer }

        var sourceIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &sourceIsDirectory),
              sourceIsDirectory.boolValue else { return }

        let descendantPrefix = sourcePath == "/" ? "/" : sourcePath + "/"
        guard !destinationPath.hasPrefix(descendantPrefix) else {
            throw FileOperationError.invalidTransfer
        }
    }

    private static func isSameVolume(_ sourceURL: URL, _ destinationURL: URL) throws -> Bool {
        let sourceVolume = try sourceURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let destinationVolume = try destinationURL.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        guard let sourceVolume, let destinationVolume else { return false }
        return sourceVolume.isEqual(destinationVolume)
    }
}

/// Records what an operation did, so it can be reversed (brief §8.6).
struct UndoableOperation: Sendable {
    let label: String
    let undo: @Sendable () async throws -> Void
}

extension FileOperations {

    func createFolderUndoable(named name: String, in parent: URL) throws -> (URL, UndoableOperation) {
        let folder = try createFolder(named: name, in: parent)
        let operation = UndoableOperation(label: "New Folder") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: folder, resultingItemURL: &resultingURL)
        }
        return (folder, operation)
    }

    func createFileUndoable(named name: String, in parent: URL) throws -> (URL, UndoableOperation) {
        let file = try createFile(named: name, in: parent)
        let operation = UndoableOperation(label: "New File") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: file, resultingItemURL: &resultingURL)
        }
        return (file, operation)
    }

    func createTextFileUndoable(in parent: URL) throws -> (URL, UndoableOperation) {
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent.path))
        let name = uniqueName("Untitled.txt", existing: existing)
        return try createFileUndoable(named: name, in: parent)
    }

    func duplicateUndoable(_ url: URL) throws -> (URL, UndoableOperation) {
        let duplicateURL = try duplicate(url)
        let operation = UndoableOperation(label: "Duplicate") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: duplicateURL, resultingItemURL: &resultingURL)
        }
        return (duplicateURL, operation)
    }

    func compressUndoable(_ url: URL) throws -> (URL, UndoableOperation) {
        let archiveURL = try compress(url)
        let operation = UndoableOperation(label: "Compress") {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: archiveURL, resultingItemURL: &resultingURL)
        }
        return (archiveURL, operation)
    }

    /// Transfers an item and returns an undo step for same-volume moves, copies and cross-volume moves.
    func transferUndoable(_ url: URL, into folder: URL, copy: Bool) throws -> (URL, UndoableOperation) {
        try Self.validateTransfer(url, into: folder)
        let existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let name = uniqueName(url.lastPathComponent, existing: existing)
        let destination = folder.appendingPathComponent(name)
        let sameVolume = try Self.isSameVolume(url, folder)

        if copy || !sameVolume {
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                throw FileOperationError.failed(error.localizedDescription)
            }
            if copy {
                let operation = UndoableOperation(label: "Copy") {
                    var resultingURL: NSURL?
                    try FileManager.default.trashItem(at: destination, resultingItemURL: &resultingURL)
                }
                return (destination, operation)
            }
            let originalBinURL: URL?
            do {
                originalBinURL = try trash(url)
            } catch {
                throw FileOperationError.copiedButOriginalKept(url.lastPathComponent)
            }
            let operation = UndoableOperation(label: "Move") {
                if let originalBinURL { try FileManager.default.moveItem(at: originalBinURL, to: url) }
                var resultingURL: NSURL?
                try FileManager.default.trashItem(at: destination, resultingItemURL: &resultingURL)
            }
            return (destination, operation)
        }

        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        let operation = UndoableOperation(label: "Move") {
            guard !FileManager.default.fileExists(atPath: url.path) else {
                throw FileOperationError.nameInUse(url.lastPathComponent)
            }
            try FileManager.default.moveItem(at: destination, to: url)
        }
        return (destination, operation)
    }

    /// Renames and returns the undo step that renames it back.
    func renameUndoable(_ url: URL, to newName: String) throws -> (URL, UndoableOperation) {
        let renamed = try rename(url, to: newName)
        let original = url.lastPathComponent
        let operation = UndoableOperation(label: "Rename") {
            _ = try FileOperations().rename(renamed, to: original)
        }
        return (renamed, operation)
    }

    /// Moves to the Bin and returns the undo step that restores the item from the Bin.
    func trashUndoable(_ url: URL) throws -> UndoableOperation? {
        guard let binURL = try trash(url) else { return nil }
        let original = url
        return UndoableOperation(label: "Move to Bin") {
            try FileManager.default.moveItem(at: binURL, to: original)
        }
    }
}
