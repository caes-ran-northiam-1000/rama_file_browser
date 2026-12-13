import Foundation

/// What a tab shows: a real folder or a virtual list.
enum Location: Hashable, Codable, Sendable {
    case folder(URL)
    case recents
    case starred
    case pinned
    case tag(String)
    case search(SearchQuery)
    case smartFolder(SavedSearch)
}
