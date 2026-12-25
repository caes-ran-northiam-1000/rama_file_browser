import AppKit
import Foundation

/// Bridges asynchronous filesystem undo/redo commands into the window's native UndoManager.
@MainActor
final class FileUndoCoordinator: NSObject {
    static let shared = FileUndoCoordinator()
    private(set) var lastError: String?
    private var isExecuting = false

    func register(_ operation: UndoableOperation, with manager: UndoManager?) {
        guard let manager else { return }
        manager.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                guard !target.isExecuting else { return }
                target.isExecuting = true
                defer { target.isExecuting = false }
                do {
                    let inverse = try await operation.undo()
                    target.lastError = nil
                    target.register(inverse, with: manager)
                    NotificationCenter.default.post(name: .rbwmUndoCompleted, object: nil)
                } catch {
                    target.lastError = error.localizedDescription
                    NSLog("RBWM undo/redo failed: %@", error.localizedDescription)
                    NotificationCenter.default.post(name: .rbwmUndoFailed, object: error.localizedDescription)
                    target.register(operation, with: manager)
                }
            }
        }
        manager.setActionName(operation.label)
    }
}
