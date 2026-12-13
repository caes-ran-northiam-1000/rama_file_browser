import Foundation

/// One line in the activity log. ActivityLog retains at most 500 bounded entries.
struct ActivityEntry: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case open, copy, tag, comment, commit, createFolder, rename, duplicate, moveToBin, move, star, quickAction
    }

    let id: UUID
    let date: Date
    let kind: Kind
    let text: String
    let location: String?
    let details: String?

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: Kind,
        text: String,
        location: String? = nil,
        details: String? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.text = text
        self.location = location
        self.details = details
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
