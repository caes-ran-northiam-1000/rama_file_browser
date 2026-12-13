import Foundation
import Observation

/// Pane that sits in the right-hand inspector slot. One at a time (design part 2).
enum RightPanel: String, Codable, Sendable { case git, comments, info }

private struct StoredWindowSession: Codable {
    var version = 1
    var tabs: [TabSnapshot]
    var selectedTabIndex: Int
    var recentlyClosed: [ClosedTab]
}

/// A closed tab kept for Cmd-Shift-T (the last 10 are kept).
struct ClosedTab: Codable, Hashable, Sendable {
    let location: Location
    let viewMode: ViewMode
    let sortKey: SortKey
    let sortAscending: Bool
}

/// One window: its tabs, the display toggles and the shared right-hand panes.
/// The terminal group is per window and shared by all tabs (design part 4).
@MainActor @Observable
final class WindowModel {
    static let closedTabLimit = 10

    var tabs: [TabModel]
    var selectedTabID: TabModel.ID
    private(set) var recentlyClosed: [ClosedTab] = []
    var showSidebar = true { didSet { UserDefaults.standard.set(showSidebar, forKey: "rbwm.showSidebar") } }
    var showPathBar = true { didSet { UserDefaults.standard.set(showPathBar, forKey: "rbwm.showPathBar") } }
    var showHidden = false { didSet { UserDefaults.standard.set(showHidden, forKey: "rbwm.showHidden") } }
    var cardSize: CardSizePreset = CardSizePreset(rawValue: UserDefaults.standard.string(forKey: "rbwm.cardSize") ?? "medium") ?? .medium {
        didSet { UserDefaults.standard.set(cardSize.rawValue, forKey: "rbwm.cardSize") }
    }
    var rightPanel: RightPanel?
    var inspectedFolderURL: URL?
    var showViewOptions = false
    var terminalOpen = false   // shared by all tabs in this window (design part 5)
    var quickActionsOpen = false
    var cornerStyle: CornerStyle = CornerStyle(rawValue: UserDefaults.standard.string(forKey: "rbwm.cornerStyle") ?? "medium") ?? .medium {
        didSet { UserDefaults.standard.set(cornerStyle.rawValue, forKey: "rbwm.cornerStyle") }
    }

    init(initialTab: TabModel) {
        let defaults = UserDefaults.standard
        let hasStartFolderArgument = ProcessInfo.processInfo.arguments.contains("-rbwmStartFolder")
        if !hasStartFolderArgument,
           let data = defaults.data(forKey: "rbwm.windowSession"),
           let stored = try? JSONDecoder().decode(StoredWindowSession.self, from: data),
           stored.version == 1,
           !stored.tabs.isEmpty {
            let restoredTabs = stored.tabs.map(TabModel.init(snapshot:))
            self.tabs = restoredTabs
            let selectedIndex = min(max(stored.selectedTabIndex, 0), restoredTabs.count - 1)
            self.selectedTabID = restoredTabs[selectedIndex].id
            self.recentlyClosed = Array(stored.recentlyClosed.suffix(Self.closedTabLimit))
        } else {
            self.tabs = [initialTab]
            self.selectedTabID = initialTab.id
            self.recentlyClosed = []
        }
        self.showSidebar = defaults.object(forKey: "rbwm.showSidebar") as? Bool ?? true
        self.showPathBar = defaults.object(forKey: "rbwm.showPathBar") as? Bool ?? true
        self.showHidden = defaults.bool(forKey: "rbwm.showHidden")
    }

    func restoreRecentlyClosed() -> TabModel? {
        guard let closed = recentlyClosed.popLast() else { return nil }
        let tab = TabModel(location: closed.location, viewMode: closed.viewMode)
        tab.sortKey = closed.sortKey
        tab.sortAscending = closed.sortAscending
        tabs.append(tab)
        selectedTabID = tab.id
        persistSession()
        return tab
    }

    /// Persists navigation, view and selection state for every tab.
    func persistSession() {
        let selectedIndex = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        let stored = StoredWindowSession(
            tabs: tabs.map(\.snapshot),
            selectedTabIndex: selectedIndex,
            recentlyClosed: recentlyClosed
        )
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: "rbwm.windowSession")
    }

    /// Records a closed tab for Cmd-Shift-T, keeping only the most recent ten.
    func recordClosed(_ tab: TabModel) {
        let entry = ClosedTab(
            location: tab.location,
            viewMode: tab.viewMode,
            sortKey: tab.sortKey,
            sortAscending: tab.sortAscending
        )
        recentlyClosed.append(entry)
        if recentlyClosed.count > Self.closedTabLimit {
            recentlyClosed.removeFirst(recentlyClosed.count - Self.closedTabLimit)
        }
        persistSession()
    }
}
