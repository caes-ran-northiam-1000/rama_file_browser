import Foundation

/// Errors from reading or writing the Application Support JSON files (brief §14).
enum PersistenceError: Error, Equatable, Sendable {
    case decodeFailed(String)
    case writeFailed(String)
}

/// A loaded value, plus a notice the UI can show when the saved data was reset (brief §14).
struct LoadResult<T: Sendable>: Sendable {
    let value: T
    let notice: String?
}

/// Reads and writes versioned JSON in ~/Library/Application Support/RBWM/ (brief §14).
/// Writes are atomic. A file that fails to decode is kept as .bak, and callers can
/// start from defaults with a notice (see loadOrDefault).
actor PersistenceStore {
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

    /// Strict load. Throws PersistenceError.decodeFailed when the file exists but is unreadable.
    func load<T: Decodable & Sendable>(_ type: T.Type, from name: String) throws -> T? {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try Self.makeDecoder().decode(T.self, from: data)
        } catch {
            backUp(url)
            throw PersistenceError.decodeFailed(name)
        }
    }

    /// Startup-safe load. A corrupt file yields the default value and a notice, so the app still launches.
    func loadOrDefault<T: Decodable & Sendable>(
        _ type: T.Type,
        from name: String,
        default value: T
    ) throws -> LoadResult<T> {
        do {
            let loaded = try load(type, from: name)
            return LoadResult(value: loaded ?? value, notice: nil)
        } catch PersistenceError.decodeFailed {
            return LoadResult(value: value, notice: Self.resetNotice)
        }
    }

    func save<T: Encodable & Sendable>(_ value: T, to name: String) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try Self.makeEncoder().encode(value)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            throw PersistenceError.writeFailed(name)
        }
    }

    /// Keeps the unreadable file as .bak for inspection. Failure here must not hide the decode error.
    private func backUp(_ url: URL) {
        let backup = url.appendingPathExtension("bak")
        // best-effort: a stale backup is safe to replace
        try? FileManager.default.removeItem(at: backup)
        // best-effort: the caller still receives the decode error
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
