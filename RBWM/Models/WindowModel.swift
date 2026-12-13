import Foundation
import Observation

/// Pane that sits in the right-hand inspector slot. One at a time (design part 2).
enum RightPanel: String, Codable, Sendable { case git, comments, info }

enum BrowserPane: String, Codable, Sendable {
    case primary
    case secondary
}

private struct StoredWindowSession: Codable {
    var version = 3
    var tabs: [TabSnapshot]
    var selectedTabID: UUID?
    var selectedTabIndex: Int
    var recentlyClosed: [ClosedTab]
    var dualPaneEnabled: Bool?
    var secondaryTabID: UUID?
    var activePane: BrowserPane?
}

/// A closed tab kept for Cmd-Shift-T (the last 10 are kept).
struct ClosedTab: Codable, Hashable, Sendable {
    let location: Location
    let viewMode: ViewMode
    let sortKey: SortKey
    let sortAscending: Bool
}

/// One window: its tabs, the display toggles and the shared right-hand panes.
/// Session state is isolated by the SwiftUI scene identifier.
@MainActor @Observable
final class WindowModel {
    static let closedTabLimit = 10

    private let sessionID: String
    private var sessionStorageKey: String { "rbwm.windowSession.\(sessionID)" }

    var tabs: [TabModel]
    var selectedTabID: TabModel.ID
    var secondaryTabID: TabModel.ID?
    var dualPaneEnabled = false
    var activePane: BrowserPane = .primary
    private(set) var recentlyClosed: [ClosedTab] = []

    var primaryTab: TabModel {
        tabs.first { $0.id == selectedTabID } ?? tabs[0]
    }

    var secondaryTab: TabModel? {
        guard dualPaneEnabled, let secondaryTabID else { return nil }
        return tabs.first { $0.id == secondaryTabID }
    }

    var activeTabID: UUID {
        activePane == .secondary ? (secondaryTabID ?? selectedTabID) : selectedTabID
    }

    var activeTab: TabModel {
        tabs.first { $0.id == activeTabID } ?? primaryTab
    }
    var showSidebar = true { didSet { UserDefaults.standard.set(showSidebar, forKey: "rbwm.showSidebar") } }
    var showPathBar = true { didSet { UserDefaults.standard.set(showPathBar, forKey: "rbwm.showPathBar") } }
    var showHidden = false { didSet { UserDefaults.standard.set(showHidden, forKey: "rbwm.showHidden") } }
    var cardSize: CardSizePreset = CardSizePreset(rawValue: UserDefaults.standard.string(forKey: "rbwm.cardSize") ?? "medium") ?? .medium {
        didSet { UserDefaults.standard.set(cardSize.rawValue, forKey: "rbwm.cardSize") }
    }
    var rightPanel: RightPanel?
    var inspectedFolderURL: URL?
    var showViewOptions = false
    var terminalOpen = false
    var quickActionsOpen = false
    var cornerStyle: CornerStyle = CornerStyle(rawValue: UserDefaults.standard.string(forKey: "rbwm.cornerStyle") ?? "medium") ?? .medium {
        didSet { UserDefaults.standard.set(cornerStyle.rawValue, forKey: "rbwm.cornerStyle") }
    }

    init(initialTab: TabModel, sessionID: String = "default") {
        let normalizedID = sessionID.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        self.sessionID = normalizedID.isEmpty ? UUID().uuidString : normalizedID

        let defaults = UserDefaults.standard
        let hasStartFolderArgument = ProcessInfo.processInfo.arguments.contains("-rbwmStartFolder")
        let savedData = defaults.data(forKey: "rbwm.windowSession.\(self.sessionID)")
        let legacyData = savedData == nil ? defaults.data(forKey: "rbwm.windowSession") : nil
        let data = savedData ?? legacyData

        if !hasStartFolderArgument,
           let data,
           let stored = try? JSONDecoder().decode(StoredWindowSession.self, from: data),
           (1...3).contains(stored.version),
           !stored.tabs.isEmpty {
            let restoredTabs = stored.tabs.map(TabModel.init(snapshot:))
            let selectedIndex = min(max(stored.selectedTabIndex, 0), restoredTabs.count - 1)
            let restoredID = stored.selectedTabID.flatMap { savedID in
                restoredTabs.contains(where: { $0.id == savedID }) ? savedID : nil
            }
            let primaryID = restoredID ?? restoredTabs[selectedIndex].id
            self.tabs = restoredTabs
            self.selectedTabID = primaryID
            let restoredSecondaryID = stored.secondaryTabID.flatMap { savedID in
                restoredTabs.contains(where: { $0.id == savedID }) && savedID != primaryID ? savedID : nil
            }
            self.secondaryTabID = stored.dualPaneEnabled == true ? restoredSecondaryID : nil
            self.dualPaneEnabled = self.secondaryTabID != nil
            self.activePane = self.dualPaneEnabled && stored.activePane == .secondary ? .secondary : .primary
            self.recentlyClosed = Array(stored.recentlyClosed.suffix(Self.closedTabLimit))
        } else {
            self.tabs = [initialTab]
            self.selectedTabID = initialTab.id
            self.secondaryTabID = nil
            self.dualPaneEnabled = false
            self.activePane = .primary
            self.recentlyClosed = []
        }

        self.showSidebar = defaults.object(forKey: "rbwm.showSidebar") as? Bool ?? true
        self.showPathBar = defaults.object(forKey: "rbwm.showPathBar") as? Bool ?? true
        self.showHidden = defaults.bool(forKey: "rbwm.showHidden")

        // Migrate the old single-window session into the first scene that opens.
        if legacyData != nil, !hasStartFolderArgument {
            persistSession()
            defaults.removeObject(forKey: "rbwm.windowSession")
        }
    }

    func restoreRecentlyClosed() -> TabModel? {
        guard let closed = recentlyClosed.popLast() else { return nil }
        let tab = TabModel(location: closed.location, viewMode: closed.viewMode)
        tab.sortKey = closed.sortKey
        tab.sortAscending = closed.sortAscending
        tabs.append(tab)
        assignToActivePane(tab.id)
        persistSession()
        return tab
    }

    /// Persists navigation, view and selection state for this window only.
    func persistSession() {
        let selectedIndex = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        let stored = StoredWindowSession(
            tabs: tabs.map(\.snapshot),
            selectedTabID: selectedTabID,
            selectedTabIndex: selectedIndex,
            recentlyClosed: recentlyClosed,
            dualPaneEnabled: dualPaneEnabled,
            secondaryTabID: secondaryTabID,
            activePane: activePane
        )
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: sessionStorageKey)
    }

    func focus(_ pane: BrowserPane) {
        guard pane == .primary || secondaryTab != nil else { return }
        activePane = pane
    }

    func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        if dualPaneEnabled, id == selectedTabID {
            activePane = .primary
        } else if dualPaneEnabled, id == secondaryTabID {
            activePane = .secondary
        } else {
            assignToActivePane(id)
        }
        persistSession()
    }

    func assignToActivePane(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        if dualPaneEnabled && activePane == .secondary {
            if id != selectedTabID { secondaryTabID = id }
        } else if id != secondaryTabID {
            selectedTabID = id
        }
        persistSession()
    }

    @discardableResult
    func openSecondaryPane() -> TabModel? {
        guard !dualPaneEnabled else { return secondaryTab }
        let source = activeTab
        let tab = TabModel(location: source.location, viewMode: source.viewMode)
        tab.sortKey = source.sortKey
        tab.sortAscending = source.sortAscending
        tab.filters = source.filters
        tabs.append(tab)
        secondaryTabID = tab.id
        dualPaneEnabled = true
        activePane = .secondary
        persistSession()
        return tab
    }

    func closeSecondaryPane() {
        guard dualPaneEnabled else { return }
        dualPaneEnabled = false
        secondaryTabID = nil
        activePane = .primary
        persistSession()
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
