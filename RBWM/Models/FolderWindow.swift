import Foundation

/// Window value type for opening folders in new windows.
/// The UUID allows opening the same folder in multiple windows.
struct FolderWindow: Hashable, Codable {
    let url: URL
    var id = UUID()
}
