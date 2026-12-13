import Foundation

/// A bookmark plus the last known path. Lets Recent, Starred and Pinned
/// survive moves (brief §8.10). Resolve with URL(resolvingBookmarkData:).
struct FileRef: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    var bookmark: Data
    var lastKnownPath: String

    init(id: UUID = UUID(), bookmark: Data, lastKnownPath: String) {
        self.id = id
        self.bookmark = bookmark
        self.lastKnownPath = lastKnownPath
    }
}
