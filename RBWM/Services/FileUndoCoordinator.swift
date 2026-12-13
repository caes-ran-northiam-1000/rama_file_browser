import AppKit
import Foundation

/// Bridges filesystem undo closures into the active window's native UndoManager.
@MainActor
final class FileUndoCoordinator: NSObject {
    static let shared = FileUndoCoordinator()
    private(set) var lastError: String?

    func register(_ operation: UndoableOperation, with manager: UndoManager?) {
        guard let manager else { return }
        manager.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                do {
                    try await operation.undo()
                    target.lastError = nil
                } catch {
                    target.lastError = error.localizedDescription
                    NSLog("RBWM undo failed: %@", error.localizedDescription)
                    NotificationCenter.default.post(name: .rbwmUndoFailed, object: error.localizedDescription)
                }
            }
        }
        manager.setActionName(operation.label)
    }
}
