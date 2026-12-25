import Darwin
import Foundation
import os

/// Comment file errors. The panel shows the message and a Reveal in Finder button (brief §15).
enum CommentsError: Error, Equatable, Sendable {
    case unreadable(URL)
    case writeFailed(URL)
    case notAuthor
    case targetNotFound
    case relocationConflict(URL)

    var userMessage: String {
        switch self {
        case .unreadable:
            String(localized: "error.comments.unreadable", defaultValue: "Comments for this folder couldn't be read.")
        case .writeFailed:
            String(localized: "error.comments.write", defaultValue: "The comment could not be saved.")
        case .notAuthor:
            String(localized: "error.comments.notAuthor", defaultValue: "You can edit or delete only comments you authored.")
        case .targetNotFound:
            String(localized: "error.comments.targetNotFound", defaultValue: "This comment no longer exists. Refresh the comments and try again.")
        case .relocationConflict:
            String(localized: "error.comments.relocationConflict", defaultValue: "The destination already has a separate comments record. The folder move was not completed.")
        }
    }
}

/// Reads and writes comments in a private store under Application Support, one file per folder, keyed by
/// the folder's canonical path. Browsed folders never receive a comments file. A legacy `.rbwm-comments` file
/// is read once when no private file exists yet, and it is copied into the private store on the next write.
/// Legacy files are never deleted.
actor CommentsStore {
    /// Name of the legacy in-folder file. Read for migration only.
    static let fileName = ".rbwm-comments"
    static let shared = CommentsStore()
    private static let currentVersion = 1
    private static let logger = Logger(subsystem: "com.rama.rbwm", category: "Comments")

    static var defaultStoreDirectory: URL {
        PersistenceStore.defaultDirectory.appendingPathComponent("Comments", isDirectory: true)
    }

    private let storeDirectory: URL
    private(set) var lastError: CommentsError?

    init(storeDirectory: URL = CommentsStore.defaultStoreDirectory) {
        self.storeDirectory = storeDirectory
    }

    /// The private store file for a folder. Nonisolated so views can name it for "Reveal in Finder".
    nonisolated func fileURL(in directory: URL) -> URL {
        storeDirectory.appendingPathComponent(Self.digest(for: Self.canonicalPath(directory)) + ".json")
    }

    func load(in directory: URL) throws -> CommentsFile {
        try withFileLock(in: directory, exclusive: false) {
            try readUnlocked(in: directory)
        }
    }

    func commentedItemNames(in directory: URL) throws -> Set<String> {
        Set(try load(in: directory).items.keys)
    }

    func commentCounts(in directory: URL) throws -> [String: Int] {
        try load(in: directory).items.mapValues { comments in
            comments.reduce(0) { $0 + 1 + $1.replies.count }
        }
    }

    func addComment(_ comment: Comment, toItemNamed name: String, in directory: URL) throws {
        try withFileLock(in: directory, exclusive: true) {
            var file = try readUnlocked(in: directory)
            file.items[name, default: []].append(comment)
            try writeUnlocked(file, in: directory)
        }
    }

    func addReply(_ reply: Comment, toThread rootID: UUID, itemNamed name: String, in directory: URL) throws {
        try withFileLock(in: directory, exclusive: true) {
            var file = try readUnlocked(in: directory)
            guard let index = file.items[name]?.firstIndex(where: { $0.id == rootID }) else {
                throw CommentsError.targetNotFound
            }
            file.items[name]?[index].replies.append(reply)
            try writeUnlocked(file, in: directory)
        }
    }

    func editComment(_ id: UUID, itemNamed name: String, text: String, in directory: URL) throws {
        try withFileLock(in: directory, exclusive: true) {
            var file = try readUnlocked(in: directory)
            guard var comments = file.items[name] else { throw CommentsError.targetNotFound }
            if let index = comments.firstIndex(where: { $0.id == id }) {
                guard comments[index].authorId == CommentIdentity.currentID else { throw CommentsError.notAuthor }
                comments[index].text = text
                comments[index].editedAt = Date()
                file.items[name] = comments
                try writeUnlocked(file, in: directory)
                return
            }
            for commentIndex in comments.indices {
                guard let replyIndex = comments[commentIndex].replies.firstIndex(where: { $0.id == id }) else { continue }
                guard comments[commentIndex].replies[replyIndex].authorId == CommentIdentity.currentID else {
                    throw CommentsError.notAuthor
                }
                comments[commentIndex].replies[replyIndex].text = text
                comments[commentIndex].replies[replyIndex].editedAt = Date()
                file.items[name] = comments
                try writeUnlocked(file, in: directory)
                return
            }
            throw CommentsError.targetNotFound
        }
    }

    func deleteComment(_ id: UUID, itemNamed name: String, in directory: URL) throws {
        try withFileLock(in: directory, exclusive: true) {
            var file = try readUnlocked(in: directory)
            guard var comments = file.items[name] else { throw CommentsError.targetNotFound }
            if let index = comments.firstIndex(where: { $0.id == id }) {
                guard comments[index].authorId == CommentIdentity.currentID else { throw CommentsError.notAuthor }
                comments.remove(at: index)
            } else {
                var didDelete = false
                for commentIndex in comments.indices {
                    guard let replyIndex = comments[commentIndex].replies.firstIndex(where: { $0.id == id }) else { continue }
                    guard comments[commentIndex].replies[replyIndex].authorId == CommentIdentity.currentID else {
                        throw CommentsError.notAuthor
                    }
                    comments[commentIndex].replies.remove(at: replyIndex)
                    didDelete = true
                    break
                }
                guard didDelete else { throw CommentsError.targetNotFound }
            }
            if comments.isEmpty {
                file.items.removeValue(forKey: name)
            } else {
                file.items[name] = comments
            }
            try writeUnlocked(file, in: directory)
        }
    }

    /// Re-keys multiple items as one locked write. Removing all source keys first supports swaps.
    func renameItems(_ mapping: [String: String], in directory: URL) throws {
        let effective = mapping.filter { $0.key != $0.value }
        guard !effective.isEmpty else { return }
        try withFileLock(in: directory, exclusive: true) {
            var file = try readUnlocked(in: directory)
            var moved: [(String, [Comment])] = []
            for oldName in effective.keys.sorted() {
                if let comments = file.items.removeValue(forKey: oldName), !comments.isEmpty,
                   let newName = effective[oldName] {
                    moved.append((newName, comments))
                }
            }
            guard !moved.isEmpty else { return }
            for (newName, comments) in moved {
                file.items[newName, default: []].append(contentsOf: comments)
            }
            for name in Set(moved.map(\.0)) {
                file.items[name]?.sort { $0.createdAt < $1.createdAt }
            }
            try writeUnlocked(file, in: directory)
        }
    }

    func renameItem(from oldName: String, to newName: String, in directory: URL) throws {
        try renameItems([oldName: newName], in: directory)
    }

    /// Moves a folder's private comments record when a folder crosses volumes and therefore
    /// receives a new filesystem identity. Both URLs must be generated by this store.
    func moveFolderStore(from sourceURL: URL, to destinationURL: URL) throws {
        let source = sourceURL.standardizedFileURL
        let destination = destinationURL.standardizedFileURL
        guard source != destination, FileManager.default.fileExists(atPath: source.path) else { return }
        guard source.deletingLastPathComponent() == storeDirectory.standardizedFileURL,
              destination.deletingLastPathComponent() == storeDirectory.standardizedFileURL else {
            throw CommentsError.writeFailed(destination)
        }

        let lockDirectory = storeDirectory.appendingPathComponent("Locks", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: lockDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw CommentsError.writeFailed(lockDirectory)
        }

        let lockKeys = [source.lastPathComponent, destination.lastPathComponent].sorted()
        var descriptors: [Int32] = []
        for key in lockKeys {
            let lockURL = lockDirectory.appendingPathComponent(key + ".move.lock")
            let descriptor = lockURL.path.withCString { path in
                Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK, mode_t(0o600))
            }
            guard descriptor >= 0 else {
                descriptors.forEach { _ = Darwin.close($0) }
                throw CommentsError.writeFailed(lockURL)
            }
            descriptors.append(descriptor)
        }
        defer { descriptors.forEach { _ = Darwin.close($0) } }

        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw CommentsError.relocationConflict(destination)
        }
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            throw CommentsError.writeFailed(destination)
        }
    }

    private func readUnlocked(in directory: URL) throws -> CommentsFile {
        let url = fileURL(in: directory)
        lastError = nil
        let legacyURL = directory.appendingPathComponent(Self.fileName)
        let source = FileManager.default.fileExists(atPath: url.path) ? url : legacyURL
        guard FileManager.default.fileExists(atPath: source.path) else { return CommentsFile() }
        do {
            let file = try Self.makeDecoder().decode(CommentsFile.self, from: Data(contentsOf: source))
            guard file.version == Self.currentVersion else { throw CommentsError.unreadable(url) }
            return file
        } catch {
            Self.logger.error("Comments file could not be decoded")
            lastError = .unreadable(url)
            throw CommentsError.unreadable(url)
        }
    }

    private func writeUnlocked(_ file: CommentsFile, in directory: URL) throws {
        let url = fileURL(in: directory)
        do {
            try FileManager.default.createDirectory(
                at: storeDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try Self.makeEncoder().encode(file)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Self.logger.error("Comments could not be written")
            throw CommentsError.writeFailed(url)
        }
    }

    /// Open obtains a flock-style advisory lock atomically. The lock file lives in the private store,
    /// so no lock or other file is ever created inside a browsed folder.
    private func withFileLock<T>(in directory: URL, exclusive: Bool, _ body: () throws -> T) throws -> T {
        let lockDirectory = storeDirectory.appendingPathComponent("Locks", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: lockDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw CommentsError.writeFailed(lockDirectory)
        }
        let lockURL = lockDirectory.appendingPathComponent(Self.digest(for: Self.canonicalPath(directory)) + ".lock")
        let lockFlag = exclusive ? O_EXLOCK : O_SHLOCK
        let descriptor = lockURL.path.withCString { path in
            Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | lockFlag, mode_t(0o600))
        }
        guard descriptor >= 0 else { throw CommentsError.writeFailed(lockURL) }
        defer { _ = Darwin.close(descriptor) }
        return try body()
    }

    private static func canonicalPath(_ directory: URL) -> String {
        directory.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Stable FNV-1a path hash: unlike Swift's randomized hashValue, this is shared by processes.
    private static func digest(for canonicalPath: String) -> String {
        let hash = canonicalPath.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { partial, byte in
            (partial ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
