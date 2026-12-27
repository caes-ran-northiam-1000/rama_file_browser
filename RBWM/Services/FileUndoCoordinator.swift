import AppKit
import Foundation

/// A small locked result box lets a synchronous NSUndoManager callback wait for off-main work.
private enum UndoOperationOutcome {
    case success(UndoableOperation)
    case failure(String)
    case stale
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

    /// Synchronous registration is explicitly session-local. Async production workflows use
    /// registerDurably so restart-safe actions are not exposed before their journal is saved.
    func register(
        _ operation: UndoableOperation,
        with manager: UndoManager?,
        durableDirection: DurableUndoDirection = .undo
    ) {
        guard let manager else { return }
        let journalID = operation.durableJournalID ?? UUID()
        let registeredOperation = operation.withDurableJournalID(journalID)
        registerRuntime(
            registeredOperation,
            with: manager,
            durableDirection: durableDirection,
            requiresPersistentJournal: false
        )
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
        registerRuntime(
            registeredOperation,
            with: manager,
            durableDirection: durableDirection,
            requiresPersistentJournal: isDurable
        )
        return isDurable
    }

    /// Registers an inverse whose descriptor and direction have already been committed
    /// by DurableOperationStore. This avoids a redundant write changing a committed action
    /// into a session-only action when the second write fails.
    func registerPersisted(
        _ operation: UndoableOperation,
        with manager: UndoManager?,
        durableDirection: DurableUndoDirection
    ) {
        guard let manager, operation.durableDescriptor != nil else { return }
        let journalID = operation.durableJournalID ?? UUID()
        registerRuntime(
            operation.withDurableJournalID(journalID),
            with: manager,
            durableDirection: durableDirection,
            requiresPersistentJournal: true
        )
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
        _ operation: UndoableOperation,
        with manager: UndoManager,
        durableDirection: DurableUndoDirection,
        requiresPersistentJournal: Bool
    ) {
        let journalID = operation.durableJournalID ?? UUID()
        manager.registerUndo(withTarget: self) { target in
            target.performNativeUndo(
                operation,
                manager: manager,
                journalID: journalID,
                direction: durableDirection,
                requiresPersistentJournal: requiresPersistentJournal
            )
        }
        manager.setActionName(operation.label)
    }

    private func performNativeUndo(
        _ operation: UndoableOperation,
        manager: UndoManager,
        journalID: UUID,
        direction: DurableUndoDirection,
        requiresPersistentJournal: Bool
    ) {
        guard !isExecuting else { return }
        isExecuting = true
        defer { isExecuting = false }

        let outcome = waitForUndoResult(
            operation,
            journalID: journalID,
            direction: direction,
            requiresPersistentJournal: requiresPersistentJournal
        )
        handleUndoOutcome(
            outcome,
            operation: operation,
            manager: manager,
            journalID: journalID,
            direction: direction,
            requiresPersistentJournal: requiresPersistentJournal
        )
    }

    private func waitForUndoResult(
        _ operation: UndoableOperation,
        journalID: UUID,
        direction: DurableUndoDirection,
        requiresPersistentJournal: Bool
    ) -> UndoOperationOutcome? {
        let semaphore = DispatchSemaphore(value: 0)
        let outcome = UndoOutcomeBox()
        Task.detached(priority: .userInitiated) {
            defer { semaphore.signal() }
            var journalStarted = false
            do {
                let inverse: UndoableOperation
                if requiresPersistentJournal {
                    guard let descriptor = operation.durableDescriptor else {
                        throw DurableOperationError.unsupportedOperation
                    }
                    guard try await DurableOperationStore.shared.beginUndoExecution(
                        journalID,
                        expectedDescriptor: descriptor,
                        expectedDirection: direction
                    ) != nil else {
                        throw DurableOperationError.undoNeedsReview
                    }
                    journalStarted = true

                    // A durable native Undo and a relaunch-recovered Undo execute exactly the
                    // same allow-listed identity-checked descriptor. The in-memory closure is
                    // reserved for explicitly session-only operations.
                    let inverseDescriptor = try DurableUndoExecutor.apply(descriptor)
                    guard try await DurableOperationStore.shared.completeUndoExecution(
                        journalID,
                        inverse: inverseDescriptor,
                        direction: direction.toggled
                    ) != nil else {
                        throw DurableOperationError.unsupportedOperation
                    }
                    inverse = inverseDescriptor
                        .makeUndoableOperation(label: operation.label)
                        .withDurableJournalID(journalID)
                } else {
                    inverse = try await operation.undo().withDurableJournalID(journalID)
                }
                outcome.set(.success(inverse))
            } catch {
                if error as? DurableOperationError == .staleUndoAction {
                    outcome.set(.stale)
                    return
                }
                if journalStarted {
                    try? await DurableOperationStore.shared.markUndoNeedsReview(journalID)
                }
                outcome.set(.failure(error.localizedDescription))
            }
        }
        semaphore.wait()
        return outcome.get()
    }

    private func handleUndoOutcome(
        _ outcome: UndoOperationOutcome?,
        operation: UndoableOperation,
        manager: UndoManager,
        journalID: UUID,
        direction: DurableUndoDirection,
        requiresPersistentJournal: Bool
    ) {
        switch outcome {
        case .success(let inverse):
            lastError = nil
            registerRuntime(
                inverse.withDurableJournalID(journalID),
                with: manager,
                durableDirection: direction.toggled,
                requiresPersistentJournal: requiresPersistentJournal
            )
            NotificationCenter.default.post(name: .rbwmUndoCompleted, object: nil)
        case .failure(let message):
            lastError = message
            NSLog("RBWM undo/redo failed: %@", message)
            NotificationCenter.default.post(name: .rbwmUndoFailed, object: message)
            // A persistent action is now Needs review in the journal. Do not put a
            // permanently blocked action back on the native menu stack.
            if !requiresPersistentJournal {
                registerRuntime(
                    operation,
                    with: manager,
                    durableDirection: direction,
                    requiresPersistentJournal: false
                )
            }
        case .none:
            let message = "The undo operation ended without returning a result."
            lastError = message
            NotificationCenter.default.post(name: .rbwmUndoFailed, object: message)
            if !requiresPersistentJournal {
                registerRuntime(
                    operation,
                    with: manager,
                    durableDirection: direction,
                    requiresPersistentJournal: false
                )
            }
        case .stale:
            let message = "This native Undo/Redo action is out of date. Open Tools → Operation Recovery to use the current saved action."
            lastError = message
            NotificationCenter.default.post(name: .rbwmUndoFailed, object: message)
        }
    }
}
