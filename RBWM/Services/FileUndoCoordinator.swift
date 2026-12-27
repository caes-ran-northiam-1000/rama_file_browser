import AppKit
import Foundation

/// A small locked result box lets a synchronous NSUndoManager callback wait for off-main work.
private enum UndoOperationOutcome {
    case success(UndoableOperation)
    case failure(String)
}

private final class UndoOutcomeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: UndoOperationOutcome?

    func set(_ value: UndoOperationOutcome) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    func get() -> UndoOperationOutcome? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

/// Bridges reversible filesystem commands into the window's native UndoManager.
///
/// NSUndoManager invokes its handler synchronously. The filesystem inverse runs on a detached
/// worker, while the handler waits so the opposite action is registered before UndoManager closes
/// its undo/redo group. The mutations here are identity-checked renames, moves and Trash restores;
/// byte-copy operations are completed before an undo command is registered in the first place.
@MainActor
final class FileUndoCoordinator: NSObject {
    static let shared = FileUndoCoordinator()

    /// Injected into every browser window so undo and redo work across window boundaries.
    let applicationUndoManager = UndoManager()
    private(set) var lastError: String?
    private var isExecuting = false

    func register(
        _ operation: UndoableOperation,
        with manager: UndoManager?,
        durableDirection: DurableUndoDirection = .undo
    ) {
        guard let manager else { return }
        let journalID = operation.durableJournalID ?? UUID()
        let registeredOperation = operation.withDurableJournalID(journalID)
        Task {
            if let descriptor = registeredOperation.durableDescriptor {
                try? await DurableOperationStore.shared.upsertUndoEntry(
                    id: journalID,
                    label: registeredOperation.label,
                    descriptor: descriptor,
                    direction: durableDirection
                )
            } else {
                try? await DurableOperationStore.shared.removeUndoEntry(journalID)
            }
        }
        manager.registerUndo(withTarget: self) { target in
            guard !target.isExecuting else { return }
            target.isExecuting = true
            defer { target.isExecuting = false }

            let semaphore = DispatchSemaphore(value: 0)
            let outcome = UndoOutcomeBox()
            Task.detached(priority: .userInitiated) {
                defer { semaphore.signal() }
                do {
                    outcome.set(.success(try await registeredOperation.undo()))
                } catch {
                    outcome.set(.failure(error.localizedDescription))
                }
            }
            semaphore.wait()

            switch outcome.get() {
            case .success(let inverse):
                target.lastError = nil
                target.register(
                    inverse.withDurableJournalID(journalID),
                    with: manager,
                    durableDirection: durableDirection.toggled
                )
                NotificationCenter.default.post(name: .rbwmUndoCompleted, object: nil)
            case .failure(let message):
                target.lastError = message
                NSLog("RBWM undo/redo failed: %@", message)
                NotificationCenter.default.post(name: .rbwmUndoFailed, object: message)
                // Preserve a retry path when an item is temporarily unavailable.
                target.register(
                    registeredOperation,
                    with: manager,
                    durableDirection: durableDirection
                )
            case .none:
                let message = "The undo operation ended without returning a result."
                target.lastError = message
                NotificationCenter.default.post(name: .rbwmUndoFailed, object: message)
                target.register(
                    registeredOperation,
                    with: manager,
                    durableDirection: durableDirection
                )
            }
        }
        manager.setActionName(operation.label)
    }
}
