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

    private var primaryURL: URL {
        urls.first ?? URL(fileURLWithPath: "/")
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .rbwmFileURLBatch)
        ProxyRepresentation(exporting: \.primaryURL)
    }
}
