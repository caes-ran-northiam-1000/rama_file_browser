import Foundation

/// What a tab shows: a real folder or a virtual list.
enum Location: Hashable, Codable, Sendable {
    case folder(URL)
    case pinned
    case recents
    case search(SearchQuery)
    case smartFolder(SavedSearch)

    private enum CodingKeys: String, CodingKey {
        case folder, pinned, recents, retiredTag = "tag", search, smartFolder
    }

    private enum AssociatedValueKeys: String, CodingKey {
        case value = "_0"
    }

    private enum EmptyKeys: String, CodingKey {
        case placeholder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.allKeys.count == 1, let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Invalid location.")
            )
        }

        switch key {
        case .folder:
            let value = try container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .folder)
            self = .folder(try value.decode(URL.self, forKey: .value))
        case .pinned:
            _ = try container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .pinned)
            self = .pinned
        case .recents:
            _ = try container.nestedContainer(keyedBy: EmptyKeys.self, forKey: key)
            self = .recents
        case .retiredTag:
            let value = try container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .retiredTag)
            _ = try value.decode(String.self, forKey: .value)
            self = .recents
        case .search:
            let value = try container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .search)
            self = .search(try value.decode(SearchQuery.self, forKey: .value))
        case .smartFolder:
            let value = try container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .smartFolder)
            self = .smartFolder(try value.decode(SavedSearch.self, forKey: .value))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .folder(let url):
            var value = container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .folder)
            try value.encode(url, forKey: .value)
        case .pinned:
            _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .pinned)
        case .recents:
            _ = container.nestedContainer(keyedBy: EmptyKeys.self, forKey: .recents)
        case .search(let query):
            var value = container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .search)
            try value.encode(query, forKey: .value)
        case .smartFolder(let savedSearch):
            var value = container.nestedContainer(keyedBy: AssociatedValueKeys.self, forKey: .smartFolder)
            try value.encode(savedSearch, forKey: .value)
        }
    }
}
