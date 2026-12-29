import Foundation

enum SearchPanelPathFormatter {
    static func displayName(for url: URL) -> String {
        url.path == "/" ? "Computer" : url.lastPathComponent
    }
}
