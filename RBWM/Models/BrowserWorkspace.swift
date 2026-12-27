import Foundation

/// A named browser workspace stores ordinary tab snapshots, not file listings or file contents.
struct BrowserWorkspace: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var updatedAt: Date
    var tabs: [TabSnapshot]
    var selectedTabID: UUID
    var showSidebar: Bool
    var showPathBar: Bool
    var showToolbar: Bool
    var showHidden: Bool
    var cardSize: CardSizePreset
    var cornerStyle: CornerStyle
    var secondaryPane: TabSnapshot? = nil
    var activePaneSide: BrowserPaneSide? = nil

    var tabCount: Int { tabs.count }
}
