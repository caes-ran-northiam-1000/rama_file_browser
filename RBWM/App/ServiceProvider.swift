import AppKit
import Foundation

/// macOS Services bridge for Finder's “Open Files in RBWM” command.
final class ServiceProvider: NSObject {
    nonisolated(unsafe) static let shared = ServiceProvider()

    @objc func openFiles(
        _ pasteboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
            error.pointee = "RBWM did not receive any file URLs." as NSString
            return
        }
        NotificationCenter.default.post(name: .rbwmOpenURLs, object: urls)
    }
}
