import Darwin
import Foundation
import os

/// Comment file errors. The panel shows the message and a Reveal in Finder button (brief §15).
enum CommentsError: Error, Equatable, Sendable {
    case unreadable(URL)
    case writeFailed(URL)
    case notAuthor
    case targetNotFound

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
        }
    }
}

/// Reads and writes .rbwm-comments files. The process-wide actor serializes app callers;
/// an advisory folder lock also coordinates separate RBWM processes and cooperating tools.
actor CommentsStore {
    static let fileName = ".rbwm-comments"
    static let shared = CommentsStore()
    private static let currentVersion = 1
    private let logger = Logger(subsystem: "com.rama.rbwm", category: "Comments")
    private(set) var lastError: CommentsError?

    static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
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
                guard comments[index].authorId == NSUserName() else { throw CommentsError.notAuthor }
                comments[index].text = text
                comments[index].editedAt = Date()
                file.items[name] = comments
                try writeUnlocked(file, in: directory)
                return
            }
            for commentIndex in comments.indices {
                guard let replyIndex = comments[commentIndex].replies.firstIndex(where: { $0.id == id }) else { continue }
                guard comments[commentIndex].replies[replyIndex].authorId == NSUserName() else {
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
                guard comments[index].authorId == NSUserName() else { throw CommentsError.notAuthor }
                comments.remove(at: index)
            } else {
                var didDelete = false
                for commentIndex in comments.indices {
                    guard let replyIndex = comments[commentIndex].replies.firstIndex(where: { $0.id == id }) else { continue }
                    guard comments[commentIndex].replies[replyIndex].authorId == NSUserName() else {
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

    private func readUnlocked(in directory: URL) throws -> CommentsFile {
        let url = Self.fileURL(in: directory)
        lastError = nil
        guard FileManager.default.fileExists(atPath: url.path) else { return CommentsFile() }
        do {
            let file = try Self.makeDecoder().decode(CommentsFile.self, from: Data(contentsOf: url))
            guard file.version == Self.currentVersion else { throw CommentsError.unreadable(url) }
            return file
        } catch {
            logger.error("Comments file could not be decoded")
            lastError = .unreadable(url)
            throw CommentsError.unreadable(url)
        }
    }

    private func writeUnlocked(_ file: CommentsFile, in directory: URL) throws {
        let url = Self.fileURL(in: directory)
        do {
            let data = try Self.makeEncoder().encode(file)
            try data.write(to: url, options: .atomic)
        } catch {
            throw CommentsError.writeFailed(url)
        }
    }

    /// flock is advisory and process-safe. A persistent lock in Application Support avoids
    /// creating files in the browsed folder (which may be read-only) and prevents inode races.
    private func withFileLock<T>(in directory: URL, exclusive: Bool, _ body: () throws -> T) throws -> T {
        let canonicalDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
        let lockDirectory = PersistenceStore.defaultDirectory
            .appendingPathComponent("Locks", isDirectory: true)
            .appendingPathComponent("Comments", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: lockDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw CommentsError.writeFailed(lockDirectory)
        }
        let lockName = Self.lockFileName(for: canonicalDirectory.path)
        let lockURL = lockDirectory.appendingPathComponent(lockName)
        let descriptor = lockURL.path.withCString { path in
            Darwin.open(path, O_CREAT | O_RDWR, mode_t(0o600))
        }
        guard descriptor >= 0 else { throw CommentsError.writeFailed(lockURL) }
        defer { _ = Darwin.flock(descriptor, LOCK_UN); _ = Darwin.close(descriptor) }
        let lockMode = exclusive ? LOCK_EX : LOCK_SH
        guard Darwin.flock(descriptor, lockMode) == 0 else { throw CommentsError.writeFailed(lockURL) }
        return try body()
    }

    /// Stable FNV-1a path hash: unlike Swift's randomized hashValue, this is shared by processes.
    private static func lockFileName(for canonicalPath: String) -> String {
        let hash = canonicalPath.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { partial, byte in
            (partial ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return String(format: "%016llx.lock", hash)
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
