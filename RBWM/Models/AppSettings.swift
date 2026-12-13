import Foundation

enum DateStyle: String, CaseIterable, Codable, Sendable { case absolute, relative }
enum IconStyle: String, CaseIterable, Codable, Sendable { case glyph, macOS, thumbnail }
enum TextSize: String, CaseIterable, Codable, Sendable {
    case small, medium, large

    var scale: CGFloat {
        switch self {
        case .small: 0.9
        case .medium: 1.0
        case .large: 1.15
        }
    }
}

/// Custom quick action: a name plus a command that receives the selected paths (design part 2).
struct QuickAction: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var command: String
}

/// The user's preferences. Defaults match the design.
struct AppSettings: Codable, Equatable, Sendable {
    var defaultViewMode: ViewMode = .grid
    var dateStyle: DateStyle = .absolute
    var cardSize: CardSizePreset = .medium
    var cornerStyle: CornerStyle = .medium
    var iconStyle: IconStyle = .glyph
    var textSize: TextSize = .medium
    var showHidden = false
    var tagNames: [TagColor: String] = [:]
    var quickActions: [QuickAction] = []
    var terminalAutoFollow = true
    var terminalAutoGitStatus = true
    var gitPathOverride: String?
    var commentsDisplayName: String?
}
