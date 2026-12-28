import XCTest
@testable import RBWM

/// Settings save and reload through PersistenceStore (brief §14, patch 15).
final class SettingsStoreTests: XCTestCase {

    private var directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("rbwm-settings-initial", isDirectory: true)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rbwm-settings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)  // best-effort cleanup of a temp folder
    }

    func testDefaultsWhenNothingSaved() async throws {
        let store = SettingsStore(store: PersistenceStore(directory: directory))
        try await store.load()
        let settings = await store.settings
        XCTAssertEqual(settings, AppSettings())
    }

    func testUpdatePersistsAcrossInstances() async throws {
        var changed = AppSettings()
        changed.cardSize = .large
        changed.showHidden = true
        changed.searchMode = .inline

        let first = SettingsStore(store: PersistenceStore(directory: directory))
        try await first.update(changed)

        let second = SettingsStore(store: PersistenceStore(directory: directory))
        try await second.load()
        let reloaded = await second.settings
        XCTAssertEqual(reloaded, changed)
        XCTAssertEqual(reloaded.searchMode, .inline)
    }

    func testLegacyTagAliasesAreIgnoredWhenLoadingSettings() async throws {
        let legacySettings = """
        {
          "defaultViewMode": "grid",
          "dateStyle": "absolute",
          "cardSize": "medium",
          "cornerStyle": "medium",
          "iconStyle": "glyph",
          "textSize": "medium",
          "showHidden": false,
          "tagNames": {"mars": "Urgent"},
          "quickActions": [],
          "terminalAutoFollow": true,
          "terminalAutoGitStatus": true,
          "gitPathOverride": null,
          "commentsDisplayName": null
        }
        """
        try Data(legacySettings.utf8).write(to: directory.appendingPathComponent("settings.json"))

        let store = SettingsStore(store: PersistenceStore(directory: directory))
        try await store.load()

        let settings = await store.settings
        XCTAssertEqual(settings, AppSettings())
        XCTAssertEqual(settings.searchMode, .external)
    }

    func testCorruptSettingsFallBackWithNotice() async throws {
        try Data("{ broken".utf8).write(to: directory.appendingPathComponent("settings.json"))
        let store = SettingsStore(store: PersistenceStore(directory: directory))
        try await store.load()
        let settings = await store.settings
        let notice = await store.notice
        XCTAssertEqual(settings, AppSettings())
        XCTAssertNotNil(notice)
    }
}
