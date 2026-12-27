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

    /// Synchronous native registration for call sites that cannot await persistence.
    /// The journal write is queued immediately; prefer registerDurably from async workflows.
    func register(
        _ operation: UndoableOperation,
        with manager: UndoManager?,
        durableDirection: DurableUndoDirection = .undo
    ) {
        guard let manager else { return }
        let journalID = operation.durableJournalID ?? UUID()
        let registeredOperation = operation.withDurableJournalID(journalID)
        Task {
            await persistDescriptor(for: registeredOperation, direction: durableDirection)
        }
        registerRuntime(registeredOperation, with: manager, durableDirection: durableDirection)
    }

    /// Persists the allow-listed inverse before making it available through NSUndoManager.
    /// Returns false when the operation has no serializable descriptor or the journal could not
    /// be written; the native in-session undo action is still registered.
    @discardableResult
    func registerDurably(
        _ operation: UndoableOperation,
        with manager: UndoManager?,
        durableDirection: DurableUndoDirection = .undo
    ) async -> Bool {
        guard let manager else { return false }
        let journalID = operation.durableJournalID ?? UUID()
        let registeredOperation = operation.withDurableJournalID(journalID)
        let isDurable = await persistDescriptor(for: registeredOperation, direction: durableDirection)
        registerRuntime(registeredOperation, with: manager, durableDirection: durableDirection)
        return isDurable
    }

    private func persistDescriptor(
        for operation: UndoableOperation,
        direction: DurableUndoDirection
    ) async -> Bool {
        guard let descriptor = operation.durableDescriptor else {
            try? await DurableOperationStore.shared.removeUndoEntry(operation.durableJournalID ?? UUID())
            return false
        }
        do {
            try await DurableOperationStore.shared.upsertUndoEntry(
                id: operation.durableJournalID ?? UUID(),
                label: operation.label,
                descriptor: descriptor,
                direction: direction
            )
            return true
        } catch {
            NSLog("RBWM durable undo journal write failed: %@", error.localizedDescription)
            return false
        }
    }

    private func registerRuntime(
        _ registeredOperation: UndoableOperation,
        with manager: UndoManager,
        durableDirection: DurableUndoDirection
    ) {
        let journalID = registeredOperation.durableJournalID ?? UUID()
        manager.registerUndo(withTarget: self) { target in
            guard !target.isExecuting else { return }
            target.isExecuting = true
            defer { target.isExecuting = false }

            let semaphore = DispatchSemaphore(value: 0)
            let outcome = UndoOutcomeBox()
            Task.detached(priority: .userInitiated) {
                defer { semaphore.signal() }
                do {
                    let inverse = try await registeredOperation.undo()
                    let journaledInverse = inverse.withDurableJournalID(journalID)
                    if let descriptor = journaledInverse.durableDescriptor {
                        do {
                            try await DurableOperationStore.shared.upsertUndoEntry(
                                id: journalID,
                                label: journaledInverse.label,
                                descriptor: descriptor,
                                direction: durableDirection.toggled
                            )
                        } catch {
                            try? await DurableOperationStore.shared.removeUndoEntry(journalID)
                            NSLog("RBWM durable undo direction could not be saved: %@", error.localizedDescription)
                        }
                    } else {
                        try? await DurableOperationStore.shared.removeUndoEntry(journalID)
                    }
                    outcome.set(.success(journaledInverse))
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
        manager.setActionName(registeredOperation.label)
    }
}
