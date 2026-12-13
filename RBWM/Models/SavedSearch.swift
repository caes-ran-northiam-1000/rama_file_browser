import Foundation

/// A reusable local search and filter definition shown as a Smart Folder.
struct SavedSearch: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var query: SearchQuery
    var filters: FilterSet
    let createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, query: SearchQuery, filters: FilterSet = FilterSet(),
         createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        self.filters = filters
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
