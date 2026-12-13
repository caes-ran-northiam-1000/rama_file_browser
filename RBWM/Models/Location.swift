import Foundation

/// What a tab shows: a real folder or a virtual list (design part 4).
enum Location: Hashable, Codable, Sendable {
    case folder(URL)
    case recents
    case starred
    case pinned
    case tag(String)          // Finder tag name; see D7
    case search(SearchQuery)  // results page (design part 10)
}
