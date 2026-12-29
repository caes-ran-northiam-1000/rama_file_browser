import Foundation

/// Returns a name that is not in `existing`, adding " copy", " copy 2" and so on.
/// The extension stays at the end: "notes copy.pdf". Unit tests are in M4 (brief §8.6).
func uniqueName(_ name: String, existing: Set<String>) -> String {
    guard existing.contains(name) else { return name }
    let ext = (name as NSString).pathExtension
    let base = (name as NSString).deletingPathExtension
    var copyIndex = 1
    while true {
        let suffix = copyIndex == 1 ? " copy" : " copy \(copyIndex)"
        let candidate = ext.isEmpty ? base + suffix : base + suffix + "." + ext
        if !existing.contains(candidate) { return candidate }
        copyIndex += 1
    }
}
