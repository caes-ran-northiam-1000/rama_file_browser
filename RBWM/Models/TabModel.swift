import Foundation
import Observation

/// Loading state of a tab's contents.
enum LoadState: Equatable, Sendable {
    case idle, loading, loaded
    case failed(String)        // user-presentable message (brief §15)
    case permissionDenied(String)
}

/// Codable tab state persisted between launches. Items are reloaded from disk, not serialized.
struct TabSnapshot: Codable, Equatable, Sendable {
    let id: UUID
    let location: Location
    let viewMode: ViewMode
    let sortKey: SortKey
    let sortAscending: Bool
    let backStack: [Location]
    let forwardStack: [Location]
    let selection: Set<URL>
    let scrollAnchor: URL?
    let filters: FilterSet

    init(
        id: UUID = UUID(),
        location: Location,
        viewMode: ViewMode,
        sortKey: SortKey,
        sortAscending: Bool,
        backStack: [Location],
        forwardStack: [Location],
        selection: Set<URL>,
        scrollAnchor: URL?,
        filters: FilterSet
    ) {
        self.id = id
        self.location = location
        self.viewMode = viewMode
        self.sortKey = sortKey
        self.sortAscending = sortAscending
        self.backStack = backStack
        self.forwardStack = forwardStack
        self.selection = selection
        self.scrollAnchor = scrollAnchor
        self.filters = filters
    }

    private enum CodingKeys: String, CodingKey {
        case id, location, viewMode, sortKey, sortAscending, backStack, forwardStack, selection, scrollAnchor, filters
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        location = try values.decode(Location.self, forKey: .location)
        viewMode = try values.decode(ViewMode.self, forKey: .viewMode)
        sortKey = try values.decode(SortKey.self, forKey: .sortKey)
        sortAscending = try values.decode(Bool.self, forKey: .sortAscending)
        backStack = try values.decode([Location].self, forKey: .backStack)
        forwardStack = try values.decode([Location].self, forKey: .forwardStack)
        selection = try values.decode(Set<URL>.self, forKey: .selection)
        scrollAnchor = try values.decodeIfPresent(URL.self, forKey: .scrollAnchor)
        filters = try values.decode(FilterSet.self, forKey: .filters)
    }
}

/// One Safari-style tab. Owns its own location, history, selection, view mode,
/// sort and filters (design part 4). Loading itself is done by services.
@MainActor @Observable
final class TabModel: Identifiable {
    let id: UUID
    private(set) var location: Location
    var viewMode: ViewMode
    var sortKey: SortKey = .name
    var sortAscending = true
    var items: [FileItem] = [] {
        didSet {
            if !isAppendingBatch {
                _ = directoryPresentationIndex.replace(with: items)
                rebuildItemIndices()
            }
            contentRevision += 1
            appendedItemRange = isAppendingBatch && isAppendingOnlyBatch
                ? oldValue.count..<items.count
                : nil
        }
    }
    private(set) var contentRevision = 0
    private(set) var appendedItemRange: Range<Int>?
    @ObservationIgnored private var directoryPresentationIndex = DirectoryPresentationIndex()
    @ObservationIgnored private var itemIndicesByURL: [URL: Int] = [:]
    @ObservationIgnored private var isAppendingBatch = false
    @ObservationIgnored private var isAppendingOnlyBatch = false
    @ObservationIgnored private var restoredViewProfilePath: String?
    var selection: Set<FileItem.ID> = []
    var scrollAnchor: FileItem.ID?
    var filters = FilterSet()
    var loadState: LoadState = .idle
    private(set) var backStack: [Location] = []
    private(set) var forwardStack: [Location] = []
    var canSaveCurrentSearch = false

    init(location: Location, viewMode: ViewMode, id: UUID = UUID()) {
        self.id = id
        self.location = location
        self.viewMode = viewMode
    }

    init(snapshot: TabSnapshot) {
        self.id = snapshot.id
        self.location = snapshot.location
        self.viewMode = snapshot.viewMode
        self.sortKey = snapshot.sortKey
        self.sortAscending = snapshot.sortAscending
        self.backStack = snapshot.backStack
        self.forwardStack = snapshot.forwardStack
        self.selection = snapshot.selection
        self.scrollAnchor = snapshot.scrollAnchor
        self.filters = snapshot.filters
    }

    /// Merges one enumerator batch by stable filesystem identity. Pure insertion batches append
    /// directly; changed entries update their existing positions without rebuilding the snapshot.
    func appendItems(_ batch: [FileItem]) {
        guard !batch.isEmpty else { return }
        let delta = directoryPresentationIndex.merge(batch)
        guard !delta.inserted.isEmpty || !delta.updated.isEmpty else { return }

        let additions = delta.inserted.compactMap { directoryPresentationIndex.item(at: $0) }
        if delta.updated.isEmpty {
            guard !additions.isEmpty else { return }
            let start = items.count
            isAppendingOnlyBatch = true
            isAppendingBatch = true
            items.append(contentsOf: additions)
            isAppendingBatch = false
            isAppendingOnlyBatch = false
            for (offset, item) in additions.enumerated() {
                itemIndicesByURL[item.url.standardizedFileURL] = start + offset
            }
            return
        }

        var mergedItems = items
        var canUpdateInPlace = true
        for url in delta.updated {
            guard let index = itemIndicesByURL[url],
                  mergedItems.indices.contains(index),
                  let replacement = directoryPresentationIndex.item(at: url) else {
                canUpdateInPlace = false
                break
            }
            mergedItems[index] = replacement
        }
        if canUpdateInPlace {
            mergedItems.append(contentsOf: additions)
        } else {
            // Recover from any stale position map using the canonical index snapshot.
            mergedItems = directoryPresentationIndex.items
        }

        isAppendingBatch = true
        isAppendingOnlyBatch = false
        items = mergedItems
        isAppendingBatch = false
        isAppendingOnlyBatch = false
        rebuildItemIndices()
    }

    private func rebuildItemIndices() {
        itemIndicesByURL.removeAll(keepingCapacity: true)
        for (index, item) in items.enumerated() {
            itemIndicesByURL[item.url.standardizedFileURL] = index
        }
    }

    func hasRestoredViewProfile(for folder: URL) -> Bool {
        restoredViewProfilePath == folder.standardizedFileURL.path
    }

    func markViewProfileRestored(for folder: URL) {
        restoredViewProfilePath = folder.standardizedFileURL.path
    }

    var snapshot: TabSnapshot {
        TabSnapshot(
            id: id,
            location: location,
            viewMode: viewMode,
            sortKey: sortKey,
            sortAscending: sortAscending,
            backStack: backStack,
            forwardStack: forwardStack,
            selection: selection,
            scrollAnchor: scrollAnchor,
            filters: filters
        )
    }

    /// Pushes the current location onto the back stack and clears the forward stack.
    func navigate(to newLocation: Location) {
        guard newLocation != location else { return }
        backStack.append(location)
        forwardStack.removeAll()
        location = newLocation
        selection.removeAll()
        scrollAnchor = nil
    }

    func updateSearch(_ query: SearchQuery) {
        guard case .search = location else { return }
        location = .search(query)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(location)
        location = previous
        selection.removeAll()
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(location)
        location = next
        selection.removeAll()
    }

    /// Parent of a folder. A no-op for virtual locations (brief §1.2 tests).
    func goUp() {
        guard case .folder(let url) = location else { return }
        let parent = url.deletingLastPathComponent()
        guard parent != url else { return }
        navigate(to: .folder(parent))
    }
}
