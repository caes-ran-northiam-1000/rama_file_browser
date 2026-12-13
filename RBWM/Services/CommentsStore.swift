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

/// Reads and writes .rbwm-comments files (brief §8.5). Each write re-reads the file first,
/// so a change pulled through git is never overwritten. A corrupt file is never overwritten.
actor CommentsStore {
    static let fileName = ".rbwm-comments"
    /// Process-wide actor: all windows and panels serialize comment file mutations.
    static let shared = CommentsStore()
    private static let currentVersion = 1
    private let logger = Logger(subsystem: "com.rama.rbwm", category: "Comments")
    /// The last load error for the current folder. The panel reads this to show the Reveal state (brief §15).
    private(set) var lastError: CommentsError?

    static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// A missing file is an empty file. Nothing is created until a comment is added (D8).
    func load(in directory: URL) throws -> CommentsFile {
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

    /// The item names that currently have at least one top-level comment.
    func commentedItemNames(in directory: URL) throws -> Set<String> {
        Set(try load(in: directory).items.keys)
    }

    /// Counts top-level comments and their replies for each item card.
    func commentCounts(in directory: URL) throws -> [String: Int] {
        try load(in: directory).items.mapValues { comments in
            comments.reduce(0) { $0 + 1 + $1.replies.count }
        }
    }

    /// Adds a top-level comment to an item, keyed by the item's file name.
    func addComment(_ comment: Comment, toItemNamed name: String, in directory: URL) throws {
        var file = try load(in: directory)
        file.items[name, default: []].append(comment)
        try save(file, in: directory)
    }

    /// Adds a reply. Threading is one level only: the reply attaches to the thread root (D15).
    func addReply(_ reply: Comment, toThread rootID: UUID, itemNamed name: String, in directory: URL) throws {
        var file = try load(in: directory)
        guard let index = file.items[name]?.firstIndex(where: { $0.id == rootID }) else {
            throw CommentsError.targetNotFound
        }
        file.items[name]?[index].replies.append(reply)
        try save(file, in: directory)
    }

    /// Edits only a top-level comment or reply authored by the current local user (D15).
    func editComment(_ id: UUID, itemNamed name: String, text: String, in directory: URL) throws {
        var file = try load(in: directory)
        guard var comments = file.items[name] else { throw CommentsError.targetNotFound }
        if let index = comments.firstIndex(where: { $0.id == id }) {
            guard comments[index].authorId == NSUserName() else { throw CommentsError.notAuthor }
            comments[index].text = text
            comments[index].editedAt = Date()
            file.items[name] = comments
            try save(file, in: directory)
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
            try save(file, in: directory)
            return
        }
        throw CommentsError.targetNotFound
    }

    /// Deletes only a top-level comment or reply authored by the current local user (D15).
    func deleteComment(_ id: UUID, itemNamed name: String, in directory: URL) throws {
        var file = try load(in: directory)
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
        try save(file, in: directory)
    }

    /// Re-keys comments when an item is renamed. Existing orphaned comments under
    /// the destination name are merged in chronological order rather than lost.
    /// Folders without a comments file remain untouched.
    func renameItem(from oldName: String, to newName: String, in directory: URL) throws {
        guard oldName != newName else { return }
        let url = Self.fileURL(in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var file = try load(in: directory)
        guard let movingComments = file.items.removeValue(forKey: oldName), !movingComments.isEmpty else { return }
        let existingComments = file.items[newName] ?? []
        file.items[newName] = (existingComments + movingComments).sorted { $0.createdAt < $1.createdAt }
        try save(file, in: directory)
    }

    private func save(_ file: CommentsFile, in directory: URL) throws {
        let url = Self.fileURL(in: directory)
        do {
            let data = try Self.makeEncoder().encode(file)
            try data.write(to: url, options: .atomic)
        } catch {
            throw CommentsError.writeFailed(url)
        }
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
