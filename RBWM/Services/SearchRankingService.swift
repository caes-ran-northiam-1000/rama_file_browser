import Foundation

struct SearchFacet: Identifiable, Equatable, Sendable {
    let category: String
    let value: String
    let count: Int
    var id: String { category + "|" + value }
}

struct SearchFacetSummary: Equatable, Sendable {
    let facets: [SearchFacet]

    func values(in category: String) -> [SearchFacet] {
        facets.filter { $0.category == category }
    }
}

/// Deterministic, explainable result ranking. Name relevance dominates; recency, nearby paths
/// and pinned locations are small boosts so they cannot bury an exact filename match.
enum SearchRankingService {
    static func rank(
        _ items: [FileItem],
        for query: SearchQuery,
        pinnedURLs: Set<URL> = [],
        now: Date = Date()
    ) -> [FileItem] {
        let terms = query.text
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }
            .filter { !$0.isEmpty }
        let rootPath = query.root?.standardizedFileURL.path ?? ""
        let scored = items.enumerated().map { index, item in
            (item, score(item, terms: terms, rootPath: rootPath, pinnedURLs: pinnedURLs, now: now), index)
        }
        return scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            let nameOrder = lhs.0.name.localizedStandardCompare(rhs.0.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.2 < rhs.2
        }.map(\.0)
    }

    static func facets(for items: [FileItem]) -> SearchFacetSummary {
        var counts: [String: [String: Int]] = [:]
        let now = Date()
        for item in items {
            for category in ["Type", "Folder", "Modified", "Tag"] {
                for value in facetValues(for: item, category: category, now: now) {
                    counts[category, default: [:]][value, default: 0] += 1
                }
            }
        }

        let orderedCategories = ["Type", "Folder", "Modified", "Tag"]
        let facets = orderedCategories.flatMap { category in
            (counts[category] ?? [:]).map {
                SearchFacet(category: category, value: $0.key, count: $0.value)
            }.sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.value.localizedStandardCompare($1.value) == .orderedAscending
            }
        }
        return SearchFacetSummary(facets: facets)
    }

    static func matchesFacets(
        _ item: FileItem,
        selected: [String: Set<String>],
        now: Date = Date()
    ) -> Bool {
        selected.allSatisfy { entry in
            entry.value.isEmpty
                || !facetValues(for: item, category: entry.key, now: now).isDisjoint(with: entry.value)
        }
    }

    static func facetValues(
        for item: FileItem,
        category: String,
        now: Date = Date()
    ) -> Set<String> {
        switch category {
        case "Type":
            let fileExtension = item.url.pathExtension.lowercased()
            return [fileExtension.isEmpty ? "No extension" : ".\(fileExtension)"]
        case "Folder":
            return [item.url.deletingLastPathComponent().lastPathComponent]
        case "Tag":
            return Set(item.finderTags)
        case "Modified":
            guard let modified = item.modified else { return ["Unknown date"] }
            let days = max(0, Calendar.current.dateComponents([.day], from: modified, to: now).day ?? 0)
            let bucket = days == 0 ? "Today" : days <= 7 ? "Past week" : days <= 30 ? "Past month" : "Older"
            return [bucket]
        default:
            return []
        }
    }

    private static func score(
        _ item: FileItem,
        terms: [String],
        rootPath: String,
        pinnedURLs: Set<URL>,
        now: Date
    ) -> Int {
        let name = item.name.lowercased()
        let path = item.url.standardizedFileURL.path.lowercased()
        var result = 0
        for term in terms {
            if name == term {
                result += 1_000
            } else if name.hasPrefix(term) {
                result += 700
            } else if name.contains(term) {
                result += 450
            } else if path.contains(term) {
                result += 180
            }
        }
        if !rootPath.isEmpty {
            let normalizedRoot = rootPath.lowercased()
            if path.hasPrefix(normalizedRoot) {
                let relativeDepth = path.dropFirst(min(path.count, normalizedRoot.count))
                    .filter { $0 == "/" }.count
                result += max(0, 80 - relativeDepth * 8)
            }
        }
        if pinnedURLs.contains(item.url.standardizedFileURL) { result += 120 }
        if let modified = item.modified {
            let ageDays = max(0, now.timeIntervalSince(modified) / 86_400)
            result += max(0, 60 - Int(ageDays / 2))
        }
        return result
    }
}
