import Foundation

/// Builds spreadsheet-safe CSV without changing the stored activity entries.
enum ActivityCSVExporter {
    static func csv(for entries: [ActivityEntry]) -> String {
        let rows = [["Date", "Type", "Action", "Location", "Details"]]
            + entries.map { entry in
                [
                    entry.date.ISO8601Format(),
                    entry.kind.rawValue,
                    entry.text,
                    entry.location ?? "",
                    entry.details ?? ""
                ]
            }
        return rows
            .map { $0.map(csvField).joined(separator: ",") }
            .joined(separator: "\r\n") + "\r\n"
    }

    /// Prefixes formula-like values so spreadsheet applications treat them as text.
    /// Quoting and quote doubling are then applied according to CSV field rules.
    static func csvField(_ value: String) -> String {
        let firstMeaningfulScalar = value.unicodeScalars.first {
            !CharacterSet.whitespacesAndNewlines.contains($0)
                && !CharacterSet.controlCharacters.contains($0)
        }
        let formulaPrefixes = "=+-@".unicodeScalars
        let safeValue: String
        if let firstMeaningfulScalar, formulaPrefixes.contains(firstMeaningfulScalar) {
            safeValue = "'" + value
        } else {
            safeValue = value
        }
        let escaped = safeValue.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
