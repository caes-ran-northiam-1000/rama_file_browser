import Foundation

extension Location {
    /// The title shown on a tab and in the sidebar.
    var displayName: String {
        switch self {
        case .folder(let url): url.path == "/" ? "/" : url.lastPathComponent
        case .pinned: "Pin Me Homepage"
        case .recents: String(localized: "location.recents", defaultValue: "Recents")
        case .search(let query): "Search: \(query.text)"
        case .smartFolder(let savedSearch): savedSearch.name
        }
    }
}
