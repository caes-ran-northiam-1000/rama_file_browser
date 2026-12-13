import Foundation

/// One comment in a folder's comments file (design part 7, brief §8.5).
struct Comment: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// `CommentIdentity.currentID` of the author. Used for ownership checks only.
    let authorId: String
    var authorName: String     // display name from Settings
    let createdAt: Date
    var editedAt: Date?
    var text: String
    var replies: [Comment]     // one level only; empty array, not optional
}

/// The whole comments file for one folder. Keys are item file names, not paths (D8).
struct CommentsFile: Codable, Sendable {
    var version = 1
    var items: [String: [Comment]] = [:]
}

/// Ownership key for comments. A random ID is stored once per install. Login names collide across
/// machines and can be copied into a file, so they are shown as display names only and never decide ownership.
enum CommentIdentity {
    static let defaultsKey = "rbwm.commentsInstallID"

    static var currentID: String {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: defaultsKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        defaults.set(created, forKey: defaultsKey)
        return created
    }
}
