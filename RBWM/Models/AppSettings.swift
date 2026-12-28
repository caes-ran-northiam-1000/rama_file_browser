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

enum SearchMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case inline
    case external

    var id: Self { self }

    var title: String {
        switch self {
        case .inline: "Inline"
        case .external: "External"
        }
    }

    var explanation: String {
        switch self {
        case .inline: "Search stays in the current browser pane. Press Escape to return to the folder."
        case .external: "Search opens in a separate, resizable Search window."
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
    var quickActions: [QuickAction] = []
    var terminalAutoFollow = true
    var terminalAutoGitStatus = true
    var gitPathOverride: String?
    var commentsDisplayName: String?
    var searchMode: SearchMode = .external

    init() {}

    private enum CodingKeys: String, CodingKey {
        case defaultViewMode, dateStyle, cardSize, cornerStyle, iconStyle, textSize
        case showHidden, quickActions, terminalAutoFollow, terminalAutoGitStatus
        case gitPathOverride, commentsDisplayName, searchMode
    }

    /// Missing keys are treated as defaults so older settings.json files remain readable.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        defaultViewMode = try values.decodeIfPresent(ViewMode.self, forKey: .defaultViewMode) ?? .grid
        dateStyle = try values.decodeIfPresent(DateStyle.self, forKey: .dateStyle) ?? .absolute
        cardSize = try values.decodeIfPresent(CardSizePreset.self, forKey: .cardSize) ?? .medium
        cornerStyle = try values.decodeIfPresent(CornerStyle.self, forKey: .cornerStyle) ?? .medium
        iconStyle = try values.decodeIfPresent(IconStyle.self, forKey: .iconStyle) ?? .glyph
        textSize = try values.decodeIfPresent(TextSize.self, forKey: .textSize) ?? .medium
        showHidden = try values.decodeIfPresent(Bool.self, forKey: .showHidden) ?? false
        quickActions = try values.decodeIfPresent([QuickAction].self, forKey: .quickActions) ?? []
        terminalAutoFollow = try values.decodeIfPresent(Bool.self, forKey: .terminalAutoFollow) ?? true
        terminalAutoGitStatus = try values.decodeIfPresent(Bool.self, forKey: .terminalAutoGitStatus) ?? true
        gitPathOverride = try values.decodeIfPresent(String.self, forKey: .gitPathOverride)
        commentsDisplayName = try values.decodeIfPresent(String.self, forKey: .commentsDisplayName)
        searchMode = try values.decodeIfPresent(SearchMode.self, forKey: .searchMode) ?? .external
    }
}
