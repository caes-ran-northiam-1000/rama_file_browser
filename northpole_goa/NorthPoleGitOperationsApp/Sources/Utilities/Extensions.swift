import Foundation
import CoreGraphics

extension URL {
    /// The URL with a trailing slash removed, so folder comparisons are reliable.
    var standardizedFolderURL: URL {
        standardizedFileURL
    }

    /// True when the URL points at a folder on disk. Returns false if the item is missing.
    var isExistingDirectory: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

extension CGFloat {
    /// Clamps a proposed pane width to a range (brief §7). Used by ResizablePane and its tests.
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

extension String {
    /// Returns the string with a single leading uppercase letter, for example "red" becomes "Red".
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
