import Foundation

/// One line in the activity log (brief §8.10). The log keeps the last 50.
struct ActivityEntry: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case open, copy, tag, comment, commit, createFolder, rename, duplicate, moveToBin, move, star, quickAction }

    let id: UUID
    let date: Date
    let kind: Kind
    let text: String

    init(id: UUID = UUID(), date: Date = Date(), kind: Kind, text: String) {
        self.id = id
        self.date = date
        self.kind = kind
        self.text = text
    }
}

extension ActivityEntry.Kind {
    var title: String {
        switch self {
        case .open: "Opened"
        case .copy: "Copied"
        case .tag: "Tagged"
        case .comment: "Commented"
        case .commit: "Committed"
        case .createFolder: "Created folder"
        case .rename: "Renamed"
        case .duplicate: "Duplicated"
        case .moveToBin: "Moved to Bin"
        case .move: "Moved"
        case .star: "Starred"
        case .quickAction: "Quick Action"
        }
    }
}
