import CoreTransferable
import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let rbwmFileURLBatch = UTType(exportedAs: "com.rama.rbwm.file-url-batch")
}

/// Transfers the current selection as one payload when dragging within RBWM.
struct FileURLBatch: Codable, Transferable, Sendable {
    let urls: [URL]

    init(urls: [URL]) {
        var seen = Set<String>()
        self.urls = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func dragPayload(for item: URL, selectedURLs: [URL]) -> FileURLBatch {
        let itemPath = item.standardizedFileURL.path
        guard selectedURLs.contains(where: { $0.standardizedFileURL.path == itemPath }) else {
            return FileURLBatch(urls: [item])
        }
        return FileURLBatch(urls: selectedURLs)
    }

    private var primaryURL: URL {
        urls.first ?? URL(fileURLWithPath: "/")
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .rbwmFileURLBatch)
        ProxyRepresentation(exporting: \.primaryURL)
    }
}
