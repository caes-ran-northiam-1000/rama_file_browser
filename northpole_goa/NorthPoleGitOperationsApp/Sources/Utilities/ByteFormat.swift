import Foundation

/// Human-readable sizes (design parts 2 and 3). Units are B, KB, MB and GB.
enum ByteFormat {
    private nonisolated(unsafe) static let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter
    }()

    /// Formats a byte count, for example "2.4 GB" or "856 B".
    static func string(from bytes: Int64) -> String {
        formatter.string(fromByteCount: bytes)
    }

    /// Formats an optional size. Folders have no size, so they show an empty string.
    static func string(from bytes: Int64?) -> String {
        guard let bytes else { return "" }
        return string(from: bytes)
    }
}
