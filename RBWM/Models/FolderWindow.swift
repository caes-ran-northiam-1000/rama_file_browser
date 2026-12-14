import Foundation

/// Window value type for opening folders in new windows.
/// The UUID allows opening the same folder in multiple windows.
struct FolderWindow: Hashable, Codable {
    let url: URL
    var id = UUID()
}

/// A detached browser tab, including its navigation history and view settings.
struct DetachedTabWindow: Codable, Hashable, Identifiable {
    let id: UUID
    let snapshot: TabSnapshot

    init(id: UUID = UUID(), snapshot: TabSnapshot) {
        self.id = id
        self.snapshot = snapshot
    }

    static func == (lhs: DetachedTabWindow, rhs: DetachedTabWindow) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
