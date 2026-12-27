import Foundation

/// Window value type for opening independent search windows.
/// The UUID allows opening multiple searches over the same folder.
struct SearchWindow: Hashable, Codable {
    var root: URL
    var query: String = ""
    var id = UUID()
    var scope: SearchScope = .recursive
    var naturalLanguage = false
    var searchContents = false

    private enum CodingKeys: String, CodingKey {
        case root, query, id, scope, naturalLanguage, searchContents
    }

    init(
        root: URL,
        query: String = "",
        id: UUID = UUID(),
        scope: SearchScope = .recursive,
        naturalLanguage: Bool = false,
        searchContents: Bool = false
    ) {
        self.root = root
        self.query = query
        self.id = id
        self.scope = scope
        self.naturalLanguage = naturalLanguage
        self.searchContents = searchContents
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        root = try values.decode(URL.self, forKey: .root)
        query = try values.decodeIfPresent(String.self, forKey: .query) ?? ""
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        scope = try values.decodeIfPresent(SearchScope.self, forKey: .scope) ?? .recursive
        naturalLanguage = try values.decodeIfPresent(Bool.self, forKey: .naturalLanguage) ?? false
        searchContents = try values.decodeIfPresent(Bool.self, forKey: .searchContents) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(root, forKey: .root)
        try values.encode(query, forKey: .query)
        try values.encode(id, forKey: .id)
        try values.encode(scope, forKey: .scope)
        try values.encode(naturalLanguage, forKey: .naturalLanguage)
        try values.encode(searchContents, forKey: .searchContents)
    }
}


enum SearchResultLayout: String, CaseIterable, Hashable, Sendable {
    case list
    case grid
}

enum SearchResultSort: String, CaseIterable, Hashable, Sendable {
    case relevance
    case name
    case modified
    case size

    var title: String {
        switch self {
        case .relevance: "Best Match"
        case .name: "Name"
        case .modified: "Date Modified"
        case .size: "Size"
        }
    }
}
