import Foundation
import UniformTypeIdentifiers

/// One file or folder as shown in the browser. Identified by URL so reloads
/// keep selection, animation and scroll position (brief §1.2).
struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool      // false for packages such as .app
    let isPackage: Bool
    let isSymlink: Bool
    let isHidden: Bool
    let size: Int64?           // nil for folders
    let modified: Date?
    let kind: String           // localized, e.g. "PDF Document"
    let contentType: UTType?
    let finderTags: [String]

    var id: URL { url }

    /// Reads all properties in one resourceValues call. Throws if the item
    /// vanished or is unreadable. FileSystemService.keys lists what is read.
    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: FileSystemService.resourceKeys)
        let package = values.isPackage ?? false
        let directory = (values.isDirectory ?? false) && !package
        self.url = url
        self.name = values.name ?? url.lastPathComponent
        self.isPackage = package
        self.isDirectory = directory
        self.isSymlink = values.isSymbolicLink ?? false
        self.isHidden = values.isHidden ?? false
        self.size = directory ? nil : values.fileSize.map(Int64.init)
        self.modified = values.contentModificationDate
        self.kind = values.localizedTypeDescription ?? ""
        self.contentType = values.contentType
        self.finderTags = values.tagNames ?? []
    }
}

#if DEBUG
extension FileItem {
    /// Preview-only initializer. Reads nothing from disk.
    init(preview url: URL, name: String, isDirectory: Bool, size: Int64?, modified: Date?, kind: String, finderTags: [String] = []) {
        self.url = url
        self.name = name
        self.isPackage = false
        self.isDirectory = isDirectory
        self.isSymlink = false
        self.isHidden = name.hasPrefix(".")
        self.size = size
        self.modified = modified
        self.kind = kind
        self.contentType = nil
        self.finderTags = finderTags
    }
}
#endif
