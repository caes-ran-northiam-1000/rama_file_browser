import Foundation

/// Loads and saves AppSettings as settings.json (brief §14). A corrupt file falls back to defaults with a notice.
actor SettingsStore {
    private static let fileName = "settings.json"

    private(set) var settings = AppSettings()
    private(set) var notice: String?
    private var hasLoaded = false
    private let store: PersistenceStore

    init(store: PersistenceStore) {
        self.store = store
    }

    func load() async throws {
        guard !hasLoaded else { return }
        let result = try await store.loadOrDefault(AppSettings.self, from: Self.fileName, default: AppSettings())
        settings = result.value
        notice = result.notice
        hasLoaded = true
    }

    /// Replaces the settings and saves them atomically.
    func update(_ newValue: AppSettings) async throws {
        try await load()
        settings = newValue
        try await store.save(settings, to: Self.fileName)
    }
}
