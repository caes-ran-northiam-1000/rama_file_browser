import Foundation

extension Location {
    /// The title shown on a tab and in the sidebar.
    var displayName: String {
        switch self {
        case .folder(let url): url.path == "/" ? "/" : url.lastPathComponent
        case .recents: String(localized: "location.recents", defaultValue: "Recents")
        case .starred: String(localized: "location.starred", defaultValue: "Starred")
        case .pinned: String(localized: "location.pinned", defaultValue: "Pinned")
        case .tag(let name): name
        case .search(let query): "Search: \(query.text)"
        case .smartFolder(let savedSearch): savedSearch.name
        }
    }
}
