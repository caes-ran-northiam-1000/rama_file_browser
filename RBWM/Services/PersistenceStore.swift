import Foundation

/// On-disk envelope used by every Application Support JSON store.
/// Legacy unwrapped values are decoded as schema 0 and rewritten in the current envelope on save.
private struct PersistenceEnvelope<Value: Codable & Sendable>: Codable, Sendable {
    let schemaVersion: Int
    let payload: Value
}

/// Errors from reading or writing the Application Support JSON files (brief §14).
enum PersistenceError: Error, Equatable, Sendable {
    case decodeFailed(String)
    case unsupportedVersion(String, Int)
    case writeFailed(String)
}

/// A loaded value, plus a notice the UI can show when the saved data was reset (brief §14).
struct LoadResult<T: Sendable>: Sendable {
    let value: T
    let notice: String?
}

/// Reads and writes versioned JSON in ~/Library/Application Support/RBWM/.
/// Legacy unwrapped files remain readable; every subsequent save migrates them atomically.
actor PersistenceStore {
    static let shared = PersistenceStore()
    static let currentSchemaVersion = 1

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("RBWM", isDirectory: true)
    }

    static var resetNotice: String {
        String(localized: "notice.persistence.reset",
               defaultValue: "Some saved data couldn't be read, so it was reset. A backup was kept.")
    }

    private let directory: URL

    init(directory: URL = PersistenceStore.defaultDirectory) {
        self.directory = directory
    }

    /// Strict load. Legacy plain JSON is treated as schema 0 and transparently migrated on save.
    func load<T: Codable & Sendable>(_ type: T.Type, from name: String) throws -> T? {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            let decoder = Self.makeDecoder()
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               object["schemaVersion"] != nil, object["payload"] != nil {
                let envelope = try decoder.decode(PersistenceEnvelope<T>.self, from: data)
                guard envelope.schemaVersion == Self.currentSchemaVersion else {
                    throw PersistenceError.unsupportedVersion(name, envelope.schemaVersion)
                }
                return envelope.payload
            }
            return try decoder.decode(T.self, from: data)
        } catch {
            backUp(url)
            if let persistenceError = error as? PersistenceError { throw persistenceError }
            throw PersistenceError.decodeFailed(name)
        }
    }

    /// Startup-safe load. A corrupt or future-version file yields defaults and a visible notice.
    func loadOrDefault<T: Codable & Sendable>(
        _ type: T.Type,
        from name: String,
        default value: T
    ) throws -> LoadResult<T> {
        do {
            let loaded = try load(type, from: name)
            return LoadResult(value: loaded ?? value, notice: nil)
        } catch {
            return LoadResult(value: value, notice: Self.resetNotice)
        }
    }

    func save<T: Codable & Sendable>(_ value: T, to name: String) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let envelope = PersistenceEnvelope(schemaVersion: Self.currentSchemaVersion, payload: value)
            let data = try Self.makeEncoder().encode(envelope)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            throw PersistenceError.writeFailed(name)
        }
    }

    /// Keeps unreadable or unsupported data as .bak. Backup failure never hides the original error.
    private func backUp(_ url: URL) {
        let backup = url.appendingPathExtension("bak")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
