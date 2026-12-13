import Foundation

/// On-disk envelope used by every Application Support JSON store.
private struct PersistenceEnvelope<Value: Codable & Sendable>: Codable, Sendable {
    let schemaVersion: Int
    let payload: Value
}

/// Errors from reading or writing the Application Support JSON files.
enum PersistenceError: Error, Equatable, Sendable {
    case decodeFailed(String)
    case unsupportedVersion(String, Int)
    case invalidFileName(String)
    case writeFailed(String)
}

/// A loaded value, plus a notice the UI can show when saved data was reset.
struct LoadResult<T: Sendable>: Sendable {
    let value: T
    let notice: String?
}

/// Reads and writes versioned JSON in a private Application Support directory.
/// Legacy unwrapped values remain readable and are migrated on the next save.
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
        let url = try fileURL(for: name)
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
        let destination = try fileURL(for: name)
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
            let envelope = PersistenceEnvelope(schemaVersion: Self.currentSchemaVersion, payload: value)
            let data = try Self.makeEncoder().encode(envelope)
            try data.write(to: destination, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: destination.path
            )
        } catch {
            throw PersistenceError.writeFailed(name)
        }
    }

    /// Store files are single path components; callers cannot escape Application Support.
    private func fileURL(for name: String) throws -> URL {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.contains("/"),
              !name.contains("\\"),
              !name.unicodeScalars.contains(where: { $0.value == 0 }) else {
            throw PersistenceError.invalidFileName(name)
        }
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    /// Atomically replace the backup only after the replacement bytes are safely available.
    /// A failed backup attempt never deletes the last known backup.
    private func backUp(_ url: URL) {
        let backup = url.appendingPathExtension("bak")
        guard let data = try? Data(contentsOf: url) else { return }
        try? data.write(to: backup, options: .atomic)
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
