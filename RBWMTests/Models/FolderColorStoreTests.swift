import XCTest
@testable import RBWM

final class FolderColorStoreTests: XCTestCase {
    @MainActor
    func testFolderColorsPersistAndFollowMovedFolderSubtrees() throws {
        let suiteName = "rbwm-folder-colors-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FolderColorStore(defaults: defaults, defaultsKey: "test.colors")

        let original = URL(fileURLWithPath: "/tmp/Original", isDirectory: true)
        let nested = original.appendingPathComponent("Nested", isDirectory: true)
        let moved = URL(fileURLWithPath: "/tmp/Archive/Original", isDirectory: true)
        let movedNested = moved.appendingPathComponent("Nested", isDirectory: true)

        store.set(.blue, for: original)
        store.set(.orange, for: nested)
        store.remapSubtrees([
            FolderColorPathMove(source: original, destination: moved)
        ])

        XCTAssertNil(store.color(for: original))
        XCTAssertNil(store.color(for: nested))
        XCTAssertEqual(store.color(for: moved), .blue)
        XCTAssertEqual(store.color(for: movedNested), .orange)

        let reloaded = FolderColorStore(defaults: defaults, defaultsKey: "test.colors")
        XCTAssertEqual(reloaded.color(for: moved), .blue)
        XCTAssertEqual(reloaded.color(for: movedNested), .orange)
    }

    @MainActor
    func testFolderColorRemappingParticipatesInUndoAndRedo() async throws {
        let suiteName = "rbwm-folder-colors-undo-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FolderColorStore(defaults: defaults, defaultsKey: "test.colors")

        let original = URL(fileURLWithPath: "/tmp/Before", isDirectory: true)
        let renamed = URL(fileURLWithPath: "/tmp/After", isDirectory: true)
        let moves = [FolderColorPathMove(source: original, destination: renamed)]
        store.set(.purple, for: original)
        let undo = store.remapUndoCommand(moves: moves)
        store.remapSubtrees(moves)

        let redo = try await undo.undo()
        XCTAssertEqual(store.color(for: original), .purple)
        XCTAssertNil(store.color(for: renamed))

        _ = try await redo.undo()
        XCTAssertNil(store.color(for: original))
        XCTAssertEqual(store.color(for: renamed), .purple)
    }

    @MainActor
    func testFolderColorsCopyWithFoldersAndUndoRedo() async throws {
        let suiteName = "rbwm-folder-colors-copy-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FolderColorStore(defaults: defaults, defaultsKey: "test.colors")

        let source = URL(fileURLWithPath: "/tmp/Source", isDirectory: true)
        let nested = source.appendingPathComponent("Nested", isDirectory: true)
        let copy = URL(fileURLWithPath: "/tmp/Source Copy", isDirectory: true)
        let copiedNested = copy.appendingPathComponent("Nested", isDirectory: true)
        let copies = [FolderColorPathMove(source: source, destination: copy)]

        store.set(.green, for: source)
        store.set(.yellow, for: nested)
        let undo = store.copyUndoCommand(copies: copies)
        store.copySubtrees(copies)

        XCTAssertEqual(store.color(for: source), .green)
        XCTAssertEqual(store.color(for: nested), .yellow)
        XCTAssertEqual(store.color(for: copy), .green)
        XCTAssertEqual(store.color(for: copiedNested), .yellow)

        let redo = try await undo.undo()
        XCTAssertEqual(store.color(for: source), .green)
        XCTAssertNil(store.color(for: copy))
        XCTAssertNil(store.color(for: copiedNested))

        _ = try await redo.undo()
        XCTAssertEqual(store.color(for: copy), .green)
        XCTAssertEqual(store.color(for: copiedNested), .yellow)
    }


    @MainActor
    func testReplacingMoveColorUndoRestoresPreviousDestinationSubtree() async throws {
        let suiteName = "rbwm-folder-colors-replace-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FolderColorStore(defaults: defaults, defaultsKey: "test.colors")

        let source = URL(fileURLWithPath: "/tmp/SourceFolder", isDirectory: true)
        let destination = URL(fileURLWithPath: "/tmp/Destination/SourceFolder", isDirectory: true)
        let sourceChild = source.appendingPathComponent("Nested", isDirectory: true)
        let destinationChild = destination.appendingPathComponent("Nested", isDirectory: true)
        store.set(.green, for: source)
        store.set(.yellow, for: sourceChild)
        store.set(.red, for: destination)
        store.set(.purple, for: destinationChild)

        let snapshot = store.snapshotSubtrees(at: [source, destination])
        let moves = [FolderColorPathMove(source: source, destination: destination)]
        store.remapSubtrees(moves)
        let undo = store.subtreeRestorationUndoCommand(at: [source, destination], restoring: snapshot)

        let redo = try await undo.undo()
        XCTAssertEqual(store.color(for: source), .green)
        XCTAssertEqual(store.color(for: sourceChild), .yellow)
        XCTAssertEqual(store.color(for: destination), .red)
        XCTAssertEqual(store.color(for: destinationChild), .purple)

        _ = try await redo.undo()
        XCTAssertNil(store.color(for: source))
        XCTAssertNil(store.color(for: sourceChild))
        XCTAssertEqual(store.color(for: destination), .green)
        XCTAssertEqual(store.color(for: destinationChild), .yellow)
    }

}
