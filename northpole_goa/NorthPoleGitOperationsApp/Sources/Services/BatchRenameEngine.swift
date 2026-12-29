import Foundation

struct BatchRenameOptions: Hashable, Sendable {
    var prefix = ""
    var suffix = ""
    var findText = ""
    var replacementText = ""
    var addSequence = false
    var sequenceStart = 1
    var sequenceDigits = 2
}

struct BatchRenameEntry: Identifiable, Hashable, Sendable {
    let sourceURL: URL
    let targetName: String
    let issue: String?
    var id: URL { sourceURL }
    var isValid: Bool { issue == nil }
}

struct FileRenameMove: Hashable, Sendable {
    let source: URL
    let destination: URL
}

/// Pure preview and validation logic shared by the sheet and filesystem transaction.
enum BatchRenameEngine {
    static func preview(_ urls: [URL], options: BatchRenameOptions) -> [BatchRenameEntry] {
        guard let first = urls.first else { return [] }
        let parent = first.deletingLastPathComponent().standardizedFileURL
        let sameFolder = urls.allSatisfy {
            $0.deletingLastPathComponent().standardizedFileURL == parent
        }
        let sourceNames = Set(urls.map { $0.lastPathComponent.localizedLowercase })
        let proposedNames = urls.enumerated().map { index, url in
            targetName(for: url, index: index, options: options)
        }
        let targetCounts = Dictionary(grouping: proposedNames, by: \.localizedLowercase)
            .mapValues(\.count)

        return zip(urls, proposedNames).map { url, targetName in
            var issue: String?
            if !sameFolder {
                issue = "Batch rename requires items from one folder."
            } else if !isValidName(targetName) {
                issue = "The generated name is not a valid file name."
            } else if targetCounts[targetName.localizedLowercase, default: 0] > 1 {
                issue = "More than one item would receive this name."
            } else {
                let targetURL = parent.appendingPathComponent(targetName)
                if FileManager.default.fileExists(atPath: targetURL.path)
                    && !sourceNames.contains(targetName.localizedLowercase) {
                    issue = "An item with this name already exists."
                }
            }
            return BatchRenameEntry(sourceURL: url, targetName: targetName, issue: issue)
        }
    }

    private static func targetName(
        for url: URL,
        index: Int,
        options: BatchRenameOptions
    ) -> String {
        let ext = url.pathExtension
        var stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        if !options.findText.isEmpty {
            stem = stem.replacingOccurrences(of: options.findText, with: options.replacementText)
        }
        let sequence = options.addSequence
            ? " " + String(format: "%0*d", max(1, min(options.sequenceDigits, 8)), options.sequenceStart + index)
            : ""
        return options.prefix + stem + sequence + options.suffix + (ext.isEmpty ? "" : ".\(ext)")
    }

    private static func isValidName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name != "."
            && name != ".."
            && !name.contains("/")
            && !name.contains("\\")
            && name.utf8.count <= 255
            && !name.unicodeScalars.contains(where: { $0.value == 0 })
    }
}
