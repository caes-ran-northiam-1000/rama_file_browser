import Foundation

/// Where a search looks (design part 10).
enum SearchScope: String, CaseIterable, Codable, Sendable {
    case currentFolder, recursive, global
}

/// A search request. Stored in a tab's .search location.
struct SearchQuery: Hashable, Codable, Sendable {
    var text: String
    var scope: SearchScope
    var root: URL?
    var naturalLanguage: Bool
    var searchContents: Bool

    private enum CodingKeys: String, CodingKey {
        case text, scope, root, naturalLanguage, searchContents
    }

    init(
        text: String,
        scope: SearchScope,
        root: URL? = nil,
        naturalLanguage: Bool = false,
        searchContents: Bool = false
    ) {
        self.text = text
        self.scope = scope
        self.root = root
        self.naturalLanguage = naturalLanguage
        self.searchContents = searchContents
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        scope = try values.decode(SearchScope.self, forKey: .scope)
        root = try values.decodeIfPresent(URL.self, forKey: .root)
        naturalLanguage = try values.decodeIfPresent(Bool.self, forKey: .naturalLanguage) ?? false
        searchContents = try values.decodeIfPresent(Bool.self, forKey: .searchContents) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(text, forKey: .text)
        try values.encode(scope, forKey: .scope)
        try values.encodeIfPresent(root, forKey: .root)
        try values.encode(naturalLanguage, forKey: .naturalLanguage)
        try values.encode(searchContents, forKey: .searchContents)
    }
}
