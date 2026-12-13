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
    let location: Location
    let viewMode: ViewMode
    let sortKey: SortKey
    let sortAscending: Bool
    let backStack: [Location]
    let forwardStack: [Location]
    let selection: Set<URL>
    let scrollAnchor: URL?
    let filters: FilterSet
}

/// One Safari-style tab. Owns its own location, history, selection, view mode,
/// sort and filters (design part 4). Loading itself is done by services.
@MainActor @Observable
final class TabModel: Identifiable {
    let id = UUID()
    private(set) var location: Location
    var viewMode: ViewMode
    var sortKey: SortKey = .name
    var sortAscending = true
    var items: [FileItem] = [] {
        didSet { contentRevision += 1 }
    }
    private(set) var contentRevision = 0
    var selection: Set<FileItem.ID> = []
    var scrollAnchor: FileItem.ID?
    var filters = FilterSet()
    var loadState: LoadState = .idle
    private(set) var backStack: [Location] = []
    private(set) var forwardStack: [Location] = []

    init(location: Location, viewMode: ViewMode) {
        self.location = location
        self.viewMode = viewMode
    }

    init(snapshot: TabSnapshot) {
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

    var snapshot: TabSnapshot {
        TabSnapshot(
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
