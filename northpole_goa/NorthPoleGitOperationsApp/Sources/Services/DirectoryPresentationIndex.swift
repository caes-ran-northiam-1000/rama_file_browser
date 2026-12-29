import Foundation

/// Describes the effect of merging one enumeration batch into the stable directory index.
struct DirectoryPresentationDelta: Equatable, Sendable {
    let inserted: [URL]
    let updated: [URL]
    let unchanged: [URL]
}

/// Identity-indexed directory contents. URLs are canonicalized for lookup while the original
/// FileItem URL is retained for display and filesystem operations.
struct DirectoryPresentationIndex: Sendable {
    private(set) var orderedURLs: [URL] = []
    private(set) var values: [URL: FileItem] = [:]
    private(set) var urlsByExtension: [String: Set<URL>] = [:]
    private(set) var urlsByTag: [String: Set<URL>] = [:]
    private(set) var directoryURLs: Set<URL> = []

    var count: Int { values.count }
    var isEmpty: Bool { values.isEmpty }

    var items: [FileItem] {
        orderedURLs.compactMap { values[$0] }
    }

    func item(at url: URL) -> FileItem? {
        values[Self.key(url)]
    }

    func items(withExtension fileExtension: String) -> [FileItem] {
        let keys = urlsByExtension[fileExtension.lowercased()] ?? []
        return orderedURLs.compactMap { keys.contains($0) ? values[$0] : nil }
    }

    func items(tagged tag: String) -> [FileItem] {
        let keys = urlsByTag[tag] ?? []
        return orderedURLs.compactMap { keys.contains($0) ? values[$0] : nil }
    }

    func folders() -> [FileItem] {
        orderedURLs.compactMap { key in
            guard directoryURLs.contains(key) else { return nil }
            return values[key]
        }
    }

    /// Replaces the snapshot and all indexes. Use for a fresh listing, not streamed batches.
    @discardableResult
    mutating func replace(with items: [FileItem]) -> DirectoryPresentationDelta {
        let previous = Set(values.keys)
        orderedURLs.removeAll(keepingCapacity: true)
        values.removeAll(keepingCapacity: true)
        urlsByExtension.removeAll(keepingCapacity: true)
        urlsByTag.removeAll(keepingCapacity: true)
        directoryURLs.removeAll(keepingCapacity: true)
        let delta = merge(items)
        let current = Set(values.keys)
        return DirectoryPresentationDelta(
            inserted: delta.inserted,
            updated: delta.updated,
            unchanged: Array(previous.intersection(current))
        )
    }

    /// Upserts a batch in enumeration order. Existing identities are updated in place and are
    /// never appended twice, so external refreshes cannot destabilize selection or scrolling.
    @discardableResult
    mutating func merge(_ batch: [FileItem]) -> DirectoryPresentationDelta {
        var inserted: [URL] = []
        var updated: [URL] = []
        var unchanged: [URL] = []
        for item in batch {
            let key = Self.key(item.url)
            if let previous = values[key] {
                guard previous != item else {
                    unchanged.append(key)
                    continue
                }
                removeSecondaryIndexes(for: previous, key: key)
                values[key] = item
                addSecondaryIndexes(for: item, key: key)
                updated.append(key)
            } else {
                orderedURLs.append(key)
                values[key] = item
                addSecondaryIndexes(for: item, key: key)
                inserted.append(key)
            }
        }
        return DirectoryPresentationDelta(inserted: inserted, updated: updated, unchanged: unchanged)
    }

    @discardableResult
    mutating func remove(_ urls: Set<URL>) -> [URL] {
        let keys = Set(urls.map(Self.key))
        let removed = Array(keys.filter { values[$0] != nil })
        for key in removed {
            if let item = values.removeValue(forKey: key) {
                removeSecondaryIndexes(for: item, key: key)
            }
        }
        if !removed.isEmpty {
            let removedSet = Set(removed)
            orderedURLs.removeAll { removedSet.contains($0) }
        }
        return removed
    }

    private mutating func addSecondaryIndexes(for item: FileItem, key: URL) {
        let fileExtension = item.url.pathExtension.lowercased()
        if !fileExtension.isEmpty {
            urlsByExtension[fileExtension, default: []].insert(key)
        }
        for tag in item.finderTags {
            urlsByTag[tag, default: []].insert(key)
        }
        if item.isDirectory { directoryURLs.insert(key) }
    }

    private mutating func removeSecondaryIndexes(for item: FileItem, key: URL) {
        let fileExtension = item.url.pathExtension.lowercased()
        if !fileExtension.isEmpty {
            urlsByExtension[fileExtension]?.remove(key)
            if urlsByExtension[fileExtension]?.isEmpty == true { urlsByExtension.removeValue(forKey: fileExtension) }
        }
        for tag in item.finderTags {
            urlsByTag[tag]?.remove(key)
            if urlsByTag[tag]?.isEmpty == true { urlsByTag.removeValue(forKey: tag) }
        }
        directoryURLs.remove(key)
    }

    private static func key(_ url: URL) -> URL {
        url.standardizedFileURL
    }
}
