import Foundation

/// Writes preserved session bytes exactly as captured, using an atomic replacement.
enum SessionRecoveryCopyWriter {
    static func write(_ data: Data, to destination: URL) throws {
        guard destination.isFileURL else { throw SessionRecoveryCopyError.fileURLRequired }
        try data.write(to: destination, options: .atomic)
    }
}

enum SessionRecoveryCopyError: Error, Equatable, LocalizedError {
    case fileURLRequired

    var errorDescription: String? {
        "Choose a local file destination for the recovery copy."
    }
}
