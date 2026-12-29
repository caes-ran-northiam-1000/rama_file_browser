import Foundation
import Observation

/// Pane shown in the right-hand inspector slot. Only one inspector is visible at a time.
enum RightPanel: String, Codable, Sendable { case git, comments, info }

enum BrowserPaneSide: String, Codable, Sendable {
    case primary
    case secondary
}

private struct StoredWindowSession: Codable {
    var version = 7
    var tabs: [TabSnapshot]
    var selectedTabID: UUID?
    var selectedTabIndex: Int
    var recentlyClosed: [ClosedTab]
    var secondaryPane: TabSnapshot?
    var activePaneSide: BrowserPaneSide?
}

struct ClosedTab: Codable, Sendable {
    let snapshot: TabSnapshot

    var location: Location { snapshot.location }
    var viewMode: ViewMode { snapshot.viewMode }
    var sortKey: SortKey { snapshot.sortKey }
    var sortAscending: Bool { snapshot.sortAscending }

    init(snapshot: TabSnapshot) {
        self.snapshot = snapshot
    }

    private enum CodingKeys: String, CodingKey {
        case snapshot, id, location, viewMode, sortKey, sortAscending
        case backStack, forwardStack, selection, scrollAnchor, filters
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let snapshot = try values.decodeIfPresent(TabSnapshot.self, forKey: .snapshot) {
            self.snapshot = snapshot
            return
        }

        let snapshot = TabSnapshot(
            id: try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            location: try values.decode(Location.self, forKey: .location),
            viewMode: try values.decode(ViewMode.self, forKey: .viewMode),
            sortKey: try values.decode(SortKey.self, forKey: .sortKey),
            sortAscending: try values.decode(Bool.self, forKey: .sortAscending),
            backStack: try values.decodeIfPresent([Location].self, forKey: .backStack) ?? [],
            forwardStack: try values.decodeIfPresent([Location].self, forKey: .forwardStack) ?? [],
            selection: try values.decodeIfPresent(Set<URL>.self, forKey: .selection) ?? [],
            scrollAnchor: try values.decodeIfPresent(URL.self, forKey: .scrollAnchor),
            filters: try values.decodeIfPresent(FilterSet.self, forKey: .filters) ?? FilterSet()
        )
        self.snapshot = snapshot
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(snapshot, forKey: .snapshot)
    }
}

/// One window owns an independent collection of ordinary browser tabs.
@MainActor @Observable
final class WindowModel {
    static let closedTabLimit = 10
    private let sessionID: String
    private var sessionStorageKey: String { "rbwm.windowSession.\(sessionID)" }
    private var sessionRecoveryStorageKey: String { "rbwm.windowSession.recovery.\(sessionID)" }
    var sessionRecoveryData: Data? { UserDefaults.standard.data(forKey: sessionRecoveryStorageKey) }
    private(set) var sessionRecoveryNotice: String?

    var tabs: [TabModel]
    var selectedTabID: TabModel.ID
    private(set) var secondaryPane: TabModel?
    var activePaneSide: BrowserPaneSide = .primary
    private(set) var recentlyClosed: [ClosedTab] = []
    private(set) var workspaceRevision = 0

    var activeTabID: UUID { selectedTabID }
    var activeTab: TabModel { tabs.first { $0.id == selectedTabID } ?? tabs[0] }
    var activeBrowserTab: TabModel {
        activePaneSide == .secondary ? secondaryPane ?? activeTab : activeTab
    }
    var isDualPaneEnabled: Bool { secondaryPane != nil }

    func tab(withID id: UUID) -> TabModel? {
        tabs.first { $0.id == id } ?? (secondaryPane?.id == id ? secondaryPane : nil)
    }

    func setDualPaneEnabled(_ enabled: Bool) {
        if enabled {
            guard secondaryPane == nil else { return }
            let source = activeTab
            let pane = TabModel(location: source.location, viewMode: source.viewMode)
            pane.sortKey = source.sortKey
            pane.sortAscending = source.sortAscending
            pane.filters = source.filters
            secondaryPane = pane
            activePaneSide = .secondary
        } else {
            secondaryPane = nil
            activePaneSide = .primary
        }
        persistSession()
    }

    func focusPane(_ side: BrowserPaneSide) {
        guard side == .primary || secondaryPane != nil else { return }
        guard activePaneSide != side else { return }
        activePaneSide = side
        persistSession()
    }

    var showSidebar = true { didSet { UserDefaults.standard.set(showSidebar, forKey: "rbwm.showSidebar") } }
    var showPathBar = true { didSet { UserDefaults.standard.set(showPathBar, forKey: "rbwm.showPathBar") } }
    var showToolbar: Bool = UserDefaults.standard.object(forKey: "rbwm.showToolbar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showToolbar, forKey: "rbwm.showToolbar") }
    }
    var showHidden = false { didSet { UserDefaults.standard.set(showHidden, forKey: "rbwm.showHidden") } }
    var cardSize: CardSizePreset = CardSizePreset(rawValue: UserDefaults.standard.string(forKey: "rbwm.cardSize") ?? "medium") ?? .medium {
        didSet { UserDefaults.standard.set(cardSize.rawValue, forKey: "rbwm.cardSize") }
    }
    var rightPanel: RightPanel?
    var inspectedFolderURL: URL?
    var showViewOptions = false
    var terminalOpen = false
    var quickActionsOpen = false
    var showingOptionsPanel = false
    var cornerStyle: CornerStyle = CornerStyle(rawValue: UserDefaults.standard.string(forKey: "rbwm.cornerStyle") ?? "medium") ?? .medium {
        didSet { UserDefaults.standard.set(cornerStyle.rawValue, forKey: "rbwm.cornerStyle") }
    }

    // Enhanced view options
    var gridSpacing: CGFloat = UserDefaults.standard.double(forKey: "rbwm.gridSpacing") != 0
        ? UserDefaults.standard.double(forKey: "rbwm.gridSpacing")
        : 16 {
        didSet { UserDefaults.standard.set(gridSpacing, forKey: "rbwm.gridSpacing") }
    }
    var textSize: CGFloat = UserDefaults.standard.double(forKey: "rbwm.textSize") != 0
        ? UserDefaults.standard.double(forKey: "rbwm.textSize")
        : 12 {
        didSet { UserDefaults.standard.set(textSize, forKey: "rbwm.textSize") }
    }
    var labelPosition: LabelPosition = LabelPosition(rawValue: UserDefaults.standard.string(forKey: "rbwm.labelPosition") ?? "bottom") ?? .bottom {
        didSet { UserDefaults.standard.set(labelPosition.rawValue, forKey: "rbwm.labelPosition") }
    }
    var showItemInfo: Bool = UserDefaults.standard.bool(forKey: "rbwm.showItemInfo") {
        didSet { UserDefaults.standard.set(showItemInfo, forKey: "rbwm.showItemInfo") }
    }
    var showIconPreview: Bool = UserDefaults.standard.bool(forKey: "rbwm.showIconPreview") {
        didSet { UserDefaults.standard.set(showIconPreview, forKey: "rbwm.showIconPreview") }
    }
    var backgroundStyle: BackgroundStyle = BackgroundStyle(rawValue: UserDefaults.standard.string(forKey: "rbwm.backgroundStyle") ?? "default") ?? .`default` {
        didSet { UserDefaults.standard.set(backgroundStyle.rawValue, forKey: "rbwm.backgroundStyle") }
    }
    var backgroundColor: String = UserDefaults.standard.string(forKey: "rbwm.backgroundColor") ?? "#FFFFFF" {
        didSet { UserDefaults.standard.set(backgroundColor, forKey: "rbwm.backgroundColor") }
    }
    var backgroundImagePath: String? = UserDefaults.standard.string(forKey: "rbwm.backgroundImagePath") {
        didSet { UserDefaults.standard.set(backgroundImagePath, forKey: "rbwm.backgroundImagePath") }
    }

    init(initialTab: TabModel, sessionID: String = "default") {
        let normalizedID = sessionID.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        self.sessionID = normalizedID.isEmpty ? UUID().uuidString : normalizedID
        self.tabs = [initialTab]
        self.selectedTabID = initialTab.id
        self.recentlyClosed = []

        let defaults = UserDefaults.standard
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-rbwmTestSessionID"),
           let fixtureIndex = arguments.firstIndex(of: "-rbwmTestSessionFixture"),
           arguments.indices.contains(fixtureIndex + 1) {
            let fixtureURL = URL(fileURLWithPath: arguments[fixtureIndex + 1])
            if let fixtureData = try? Data(contentsOf: fixtureURL) {
                defaults.set(fixtureData, forKey: sessionStorageKey)
            }
        }
        #endif
        let hasStartFolderArgument = ProcessInfo.processInfo.arguments.contains("-rbwmStartFolder")
        restoreSession(defaults: defaults, hasStartFolderArgument: hasStartFolderArgument)

        self.showSidebar = defaults.object(forKey: "rbwm.showSidebar") as? Bool ?? true
        self.showPathBar = defaults.object(forKey: "rbwm.showPathBar") as? Bool ?? true
        self.showHidden = defaults.bool(forKey: "rbwm.showHidden")
    }

    private func restoreSession(defaults: UserDefaults, hasStartFolderArgument: Bool) {
        let savedData = defaults.data(forKey: sessionStorageKey)
        let legacyData = savedData == nil ? defaults.data(forKey: "rbwm.windowSession") : nil
        let data = savedData ?? legacyData
        let decodedSession = data.flatMap { try? JSONDecoder().decode(StoredWindowSession.self, from: $0) }
        let canRestore = decodedSession.map {
            (1...7).contains($0.version) && !$0.tabs.isEmpty
        } ?? false

        if !hasStartFolderArgument, canRestore, let stored = decodedSession {
            let restoredTabs = stored.tabs.map(TabModel.init(snapshot:))
            let selectedIndex = min(max(stored.selectedTabIndex, 0), restoredTabs.count - 1)
            let restoredID = stored.selectedTabID.flatMap { savedID in
                restoredTabs.contains(where: { $0.id == savedID }) ? savedID : nil
            }
            tabs = restoredTabs
            selectedTabID = restoredID ?? restoredTabs[selectedIndex].id
            secondaryPane = stored.secondaryPane.map(TabModel.init(snapshot:))
            activePaneSide = secondaryPane == nil ? .primary : (stored.activePaneSide ?? .primary)
            recentlyClosed = Array(stored.recentlyClosed.suffix(Self.closedTabLimit))
        } else {
            if !hasStartFolderArgument, let data {
                // Preserve the original payload before a later navigation save can replace it.
                defaults.set(data, forKey: sessionRecoveryStorageKey)
                if let version = decodedSession?.version, version > 7 {
                    let versionNotice = String(
                        localized: "This browser session was created by a newer version."
                    )
                    let schemaNotice = String(localized: "Schema version:") + " " + String(version) + "."
                    let recoveryNotice = String(
                        localized: "A fresh tab was opened, and the original session was preserved in a recovery copy."
                    )
                    sessionRecoveryNotice = [versionNotice, schemaNotice, recoveryNotice]
                        .joined(separator: " ")
                } else {
                    sessionRecoveryNotice = String(
                        localized: "The saved browser session could not be restored. A fresh tab was opened, and the original session data was preserved in a recovery copy."
                    )
                }
            }
        }

        if legacyData != nil, !hasStartFolderArgument, canRestore {
            persistSession()
            defaults.removeObject(forKey: "rbwm.windowSession")
        }
        if !hasStartFolderArgument, let stored = decodedSession,
           canRestore, stored.version < 7 {
            persistSession()
        }
    }

    func makeWorkspaceSnapshot(named name: String) -> BrowserWorkspace {
        BrowserWorkspace(
            id: UUID(),
            name: name,
            updatedAt: Date(),
            tabs: tabs.map(\.snapshot),
            selectedTabID: selectedTabID,
            showSidebar: showSidebar,
            showPathBar: showPathBar,
            showToolbar: showToolbar,
            showHidden: showHidden,
            cardSize: cardSize,
            cornerStyle: cornerStyle,
            secondaryPane: secondaryPane?.snapshot,
            activePaneSide: activePaneSide
        )
    }

    func restoreWorkspace(_ workspace: BrowserWorkspace) {
        guard !workspace.tabs.isEmpty else { return }
        let workspaceTabIDs = Set(workspace.tabs.map(\.id))
        let alreadyClosedIDs = Set(recentlyClosed.map { $0.snapshot.id })
        let displacedTabs = tabs.filter {
            !workspaceTabIDs.contains($0.id) && !alreadyClosedIDs.contains($0.id)
        }
        recentlyClosed.append(contentsOf: displacedTabs.map { ClosedTab(snapshot: $0.snapshot) })
        if recentlyClosed.count > Self.closedTabLimit {
            recentlyClosed.removeFirst(recentlyClosed.count - Self.closedTabLimit)
        }
        let restoredTabs = workspace.tabs.map(TabModel.init(snapshot:))
        tabs = restoredTabs
        selectedTabID = restoredTabs.contains(where: { $0.id == workspace.selectedTabID })
            ? workspace.selectedTabID
            : restoredTabs[0].id
        secondaryPane = workspace.secondaryPane.map(TabModel.init(snapshot:))
        activePaneSide = secondaryPane == nil ? .primary : (workspace.activePaneSide ?? .primary)
        showSidebar = workspace.showSidebar
        showPathBar = workspace.showPathBar
        showToolbar = workspace.showToolbar
        showHidden = workspace.showHidden
        cardSize = workspace.cardSize
        cornerStyle = workspace.cornerStyle
        rightPanel = nil
        inspectedFolderURL = nil
        terminalOpen = false
        quickActionsOpen = false
        showingOptionsPanel = false
        workspaceRevision &+= 1
        persistSession()
    }

    func restoreRecentlyClosed() -> TabModel? {
        guard let closed = recentlyClosed.popLast() else { return nil }
        let tab = TabModel(snapshot: closed.snapshot)
        tabs.append(tab)
        selectTab(tab.id)
        persistSession()
        return tab
    }

    func persistSession() {
        let selectedIndex = tabs.firstIndex { $0.id == selectedTabID } ?? 0
        let stored = StoredWindowSession(
            tabs: tabs.map(\.snapshot),
            selectedTabID: selectedTabID,
            selectedTabIndex: selectedIndex,
            recentlyClosed: recentlyClosed,
            secondaryPane: secondaryPane?.snapshot,
            activePaneSide: activePaneSide
        )
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: sessionStorageKey)
    }

    func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        selectedTabID = id
        persistSession()
    }

    func selectAdjacentTab(by offset: Int) {
        guard tabs.count > 1,
              let currentIndex = tabs.firstIndex(where: { $0.id == selectedTabID }),
              offset != 0 else { return }
        let normalizedOffset = offset % tabs.count
        let destinationIndex = (currentIndex + normalizedOffset + tabs.count) % tabs.count
        selectTab(tabs[destinationIndex].id)
    }

    func moveTab(_ id: UUID, by offset: Int) {
        guard let currentIndex = tabs.firstIndex(where: { $0.id == id }) else { return }
        let destinationIndex = currentIndex + offset
        guard tabs.indices.contains(destinationIndex), destinationIndex != currentIndex else { return }
        tabs.swapAt(currentIndex, destinationIndex)
        persistSession()
    }

    func moveTab(_ id: UUID, to destinationIndex: Int) {
        guard let currentIndex = tabs.firstIndex(where: { $0.id == id }),
              tabs.indices.contains(destinationIndex),
              currentIndex != destinationIndex else { return }
        let tab = tabs.remove(at: currentIndex)
        tabs.insert(tab, at: destinationIndex)
        persistSession()
    }

    func recordClosed(_ tab: TabModel) {
        let entry = ClosedTab(snapshot: tab.snapshot)
        recentlyClosed.append(entry)
        if recentlyClosed.count > Self.closedTabLimit {
            recentlyClosed.removeFirst(recentlyClosed.count - Self.closedTabLimit)
        }
        persistSession()
    }
}
