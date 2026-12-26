import XCTest
@testable import RBWM

@MainActor
final class FolderColorStoreTests: XCTestCase {
    func testFolderColorsPersistAndFollowMovedFolderSubtrees() throws {
        let suiteName = "rbwm-folder-colors-\\(UUID().uuidString)"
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

    func testFolderColorRemappingParticipatesInUndoAndRedo() async throws {
        let suiteName = "rbwm-folder-colors-undo-\\(UUID().uuidString)"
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
}
