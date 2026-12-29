import CoreTransferable
import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let rbwmFileURLBatch = UTType(exportedAs: "com.rama.rbwm.file-url-batch")
}

enum FileCutClipboard {
    static let defaultsKey = "rbwm.clipboard.cutState"
    private static let pathLookup = CutClipboardPathLookup()

    static func encode(_ urls: [URL], pasteboardChangeCount: Int) -> String {
        let paths = FileURLBatch(urls: urls).urls.map { $0.standardizedFileURL.path }
        guard !paths.isEmpty else { return "" }
        return ([String(pasteboardChangeCount)] + paths).joined(separator: "\0")
    }

    static func contains(
        _ url: URL,
        state: String,
        pasteboardChangeCount: Int
    ) -> Bool {
        pathLookup.contains(
            url.standardizedFileURL.path,
            state: state,
            pasteboardChangeCount: pasteboardChangeCount
        )
    }
}

/// Decodes each pasteboard generation once instead of splitting and scanning the state for every row.
private final class CutClipboardPathLookup: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedState: String?
    private var cachedPasteboardChangeCount: Int?
    private var cachedPaths = Set<String>()

    func contains(_ path: String, state: String, pasteboardChangeCount: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if cachedState != state || cachedPasteboardChangeCount != pasteboardChangeCount {
            cachedState = state
            cachedPasteboardChangeCount = pasteboardChangeCount
            let components = state.components(separatedBy: "\0")
            if components.count > 1, Int(components[0]) == pasteboardChangeCount {
                cachedPaths = Set(components.dropFirst())
            } else {
                cachedPaths.removeAll(keepingCapacity: true)
            }
        }
        return cachedPaths.contains(path)
    }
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

/// Reuses a stable, already-deduplicated drag payload across every visible row.
struct FileDragSelection: Sendable {
    private let selectedPaths: Set<String>
    private let selectedBatch: FileURLBatch

    init(selectedURLs: [URL]) {
        let batch = FileURLBatch(urls: selectedURLs)
        selectedBatch = batch
        selectedPaths = Set(batch.urls.map { $0.standardizedFileURL.path })
    }

    func payload(for item: URL) -> FileURLBatch {
        selectedPaths.contains(item.standardizedFileURL.path)
            ? selectedBatch
            : FileURLBatch(urls: [item])
    }
}
