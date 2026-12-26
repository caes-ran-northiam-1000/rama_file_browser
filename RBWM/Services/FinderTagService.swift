import AppKit
import Foundation

/// Reads and updates the same tag names shown by Finder. Existing unrelated tags are preserved.
enum FinderTagService {
    static let standardTags = ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Gray"]

    static func tags(on url: URL) throws -> [String] {
        try url.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
    }

    static func currentTags(on url: URL) -> [String] {
        (try? tags(on: url)) ?? []
    }

    static func toggle(_ tagName: String, on url: URL) throws {
        let existing = try tags(on: url)
        let present = existing.contains { $0.caseInsensitiveCompare(tagName) == .orderedSame }
        try set(tagName, present: !present, on: url)
    }

    static func set(_ tagName: String, present: Bool, on url: URL) throws {
        guard standardTags.contains(where: { $0.caseInsensitiveCompare(tagName) == .orderedSame }) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let existing = try tags(on: url)
        let alreadyPresent = existing.contains { $0.caseInsensitiveCompare(tagName) == .orderedSame }
        let preserved = existing.filter { $0.caseInsensitiveCompare(tagName) != .orderedSame }
        let updated = present && !alreadyPresent ? preserved + [tagName] : preserved
        if updated != existing { try setTags(updated, on: url) }
    }

    /// For a multi-selection, add the tag when at least one selected item lacks it;
    /// otherwise remove it from all selected items.
    static func shouldAdd(_ tagName: String, currentTags: [[String]]) -> Bool {
        currentTags.contains { tags in
            !tags.contains { $0.caseInsensitiveCompare(tagName) == .orderedSame }
        }
    }

    static func clear(on url: URL) throws {
        try setTags([], on: url)
    }

    static func color(for tagName: String) -> NSColor {
        switch tagName.lowercased() {
        case "red": .systemRed
        case "orange": .systemOrange
        case "yellow": .systemYellow
        case "green": .systemGreen
        case "blue": .systemBlue
        case "purple": .systemPurple
        default: .systemGray
        }
    }

    private static func setTags(_ tags: [String], on url: URL) throws {
        var values = URLResourceValues()
        values.tagNames = tags
        var mutableURL = url
        try mutableURL.setResourceValues(values)
    }
}
