import Darwin
import Foundation
import os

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
    /// The file on disk was written by a newer build. It is left untouched.
    case blockedByNewerVersion(String)
}

enum PersistenceDurability: Sendable, Equatable {
    case standard
    case durable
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
    /// Timestamped backups kept per file. Older backups are pruned after each new one.
    static let backupsToKeep = 3
    private static let logger = Logger(subsystem: "com.rama.rbwm", category: "Persistence")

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
    /// A file from a newer schema version is reported and left exactly as it is on disk.
    func load<T: Codable & Sendable>(_ type: T.Type, from name: String) throws -> T? {
        let url = try fileURL(for: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            Self.logger.error("A saved file could not be read")
            throw PersistenceError.decodeFailed(name)
        }

        let decoder = Self.makeDecoder()
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           object["schemaVersion"] != nil, object["payload"] != nil {
            let envelope: PersistenceEnvelope<T>
            do {
                envelope = try decoder.decode(PersistenceEnvelope<T>.self, from: data)
            } catch {
                backUp(url)
                throw PersistenceError.decodeFailed(name)
            }
            guard envelope.schemaVersion == Self.currentSchemaVersion else {
                throw PersistenceError.unsupportedVersion(name, envelope.schemaVersion)
            }
            return envelope.payload
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            backUp(url)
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

    func save<T: Codable & Sendable>(
        _ value: T,
        to name: String,
        durability: PersistenceDurability = .standard
    ) throws {
        let destination = try fileURL(for: name)
        // A file written by a newer build holds data this build cannot read. Overwriting it would destroy that data.
        if Self.holdsNewerVersion(destination) {
            throw PersistenceError.blockedByNewerVersion(name)
        }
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
            if durability == .durable {
                try Self.synchronizeFileAndDirectory(destination: destination, directory: directory)
            }
        } catch {
            Self.logger.error("A saved file could not be written")
            throw PersistenceError.writeFailed(name)
        }
    }

    /// Flushes the atomically replaced file and its containing directory before reporting
    /// a successful durable save. Atomic rename protects readers from partial JSON; fsync
    /// additionally asks the filesystem to commit both file data and the directory entry.
    private static func synchronizeFileAndDirectory(destination: URL, directory: URL) throws {
        let fileDescriptor = destination.path.withCString { open($0, O_RDWR) }
        guard fileDescriptor >= 0 else {
            throw PersistenceError.writeFailed(destination.lastPathComponent)
        }
        // F_FULLFSYNC asks the storage device to flush its volatile write cache.
        // Some virtual/network filesystems do not support it, so retain fsync as a safe
        // compatibility fallback while still syncing the parent directory below.
        let fullSyncResult = fcntl(fileDescriptor, F_FULLFSYNC)
        let fileSyncResult = fullSyncResult == 0 ? 0 : fsync(fileDescriptor)
        let fileCloseResult = close(fileDescriptor)
        guard fileSyncResult == 0, fileCloseResult == 0 else {
            throw PersistenceError.writeFailed(destination.lastPathComponent)
        }

        let directoryDescriptor = directory.path.withCString { open($0, O_RDONLY) }
        guard directoryDescriptor >= 0 else {
            throw PersistenceError.writeFailed(destination.lastPathComponent)
        }
        let directorySyncResult = fsync(directoryDescriptor)
        let directoryCloseResult = close(directoryDescriptor)
        guard directorySyncResult == 0, directoryCloseResult == 0 else {
            throw PersistenceError.writeFailed(destination.lastPathComponent)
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

    /// True when the file on disk was written by a newer schema version.
    private static func holdsNewerVersion(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["schemaVersion"] as? Int else { return false }
        return version > currentSchemaVersion
    }

    /// Writes a timestamped copy of a corrupt file. Earlier backups are kept until pruning removes the oldest.
    private func backUp(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else {
            Self.logger.error("A corrupt file could not be read for backup")
            return
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).\(stamp).bak")
        do {
            try data.write(to: backup, options: .atomic)
        } catch {
            Self.logger.error("A backup of a corrupt file could not be written")
            return
        }
        pruneBackups(of: url)
    }

    /// Keeps the newest `backupsToKeep` backups of one file. Millisecond stamps of equal width sort by age.
    private func pruneBackups(of url: URL) {
        let prefix = url.lastPathComponent + "."
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let backups = entries
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "bak" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for stale in backups.dropLast(Self.backupsToKeep) {
            do {
                try FileManager.default.removeItem(at: stale)
            } catch {
                Self.logger.error("An old backup could not be pruned")
            }
        }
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
