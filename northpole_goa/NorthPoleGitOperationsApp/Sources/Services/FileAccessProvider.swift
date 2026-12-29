import Foundation

/// Directory-listing abstraction used by the browser's folder view.
/// Mutations, metadata stores, Spotlight and Git have separate, purpose-built services.
protocol FileAccessProvider: Sendable {
    func list(_ directory: URL, showHidden: Bool) async throws -> [FileItem]
}
