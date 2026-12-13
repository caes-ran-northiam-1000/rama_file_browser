import Foundation

/// One comment in a folder's .rbwm-comments file (design part 7, brief §8.5).
struct Comment: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let authorId: String       // NSUserName(), stable across machines
    var authorName: String     // display name from Settings
    let createdAt: Date
    var editedAt: Date?
    var text: String
    var replies: [Comment]     // one level only; empty array, not optional
}

/// The whole .rbwm-comments file. Keys are item file names, not paths (D8).
struct CommentsFile: Codable, Sendable {
    var version = 1
    var items: [String: [Comment]] = [:]
}
