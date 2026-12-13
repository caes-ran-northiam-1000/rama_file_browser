import Foundation

/// Window value type for opening independent search windows.
/// The UUID allows opening multiple searches over the same folder.
struct SearchWindow: Hashable, Codable {
    var root: URL
    var query: String = ""
    var id = UUID()
}
