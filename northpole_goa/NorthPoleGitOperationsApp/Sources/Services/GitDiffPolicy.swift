import Foundation

enum GitDiffAssessment: Equatable, Sendable {
    case empty
    case displayable
    case binary
    case exceedsByteLimit
    case exceedsLineLimit

    var notice: String? {
        switch self {
        case .empty, .displayable: nil
        case .binary: "This change is binary and cannot be displayed as a text diff. Open the file in its associated application."
        case .exceedsByteLimit: "This patch is too large for the embedded viewer. Open the changed file externally or inspect a smaller range."
        case .exceedsLineLimit: "This patch contains too many lines for the embedded viewer. Open the changed file externally or inspect a smaller range."
        }
    }
}

enum GitDiffPolicy {
    static let maximumBytes = 2 * 1024 * 1024
    static let maximumLines = 100_000

    static func assess(_ diff: String) -> GitDiffAssessment {
        guard !diff.isEmpty else { return .empty }
        let data = Data(diff.utf8)
        if data.contains(0) || diff.contains("Binary files ") || diff.contains("GIT binary patch") {
            return .binary
        }
        guard data.count <= maximumBytes else { return .exceedsByteLimit }
        let newlineCount = diff.utf8.reduce(into: 0) { if $1 == 0x0A { $0 += 1 } }
        let lineCount = newlineCount + (diff.hasSuffix("\n") ? 0 : 1)
        return lineCount <= maximumLines ? .displayable : .exceedsLineLimit
    }
}

enum GitDiffPresentation: String, CaseIterable, Hashable, Sendable {
    case inline
    case window

    var title: String {
        switch self {
        case .inline: "Inline in Git panel"
        case .window: "Independent window"
        }
    }
}

enum GitDiffLayout: String, CaseIterable, Hashable, Sendable {
    case unified
    case sideBySide

    var title: String {
        switch self {
        case .unified: "Unified"
        case .sideBySide: "Side by Side"
        }
    }
}

enum GitDiffScope: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case unstaged
    case staged

    var id: Self { self }

    var title: String {
        switch self {
        case .unstaged: "Unstaged"
        case .staged: "Staged"
        }
    }
}
