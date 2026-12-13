import Foundation

/// Where a search looks (design part 10).
enum SearchScope: String, CaseIterable, Codable, Sendable {
    case currentFolder, recursive, global
}

/// A search request. Stored in a tab's .search location.
struct SearchQuery: Hashable, Codable, Sendable {
    var text: String
    var scope: SearchScope
    var root: URL?             // folder for the current and recursive scopes
    var naturalLanguage: Bool  // true when it came from Cmd-Shift-F (D13)
}
