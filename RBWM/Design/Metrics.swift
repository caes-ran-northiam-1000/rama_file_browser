import CoreGraphics

/// Design tokens from design part 3 and brief §5. No magic numbers in views.
enum Metrics {
    // Icon-grid cell sizes (points)
    static let fileIconCell = CGSize(width: 120, height: 140)
    static let folderIconCell = CGSize(width: 168, height: 120)
    static let gridGap: CGFloat = 16

    // Tabs
    static let tabHeight: CGFloat = 28
    static let tabMinWidth: CGFloat = 90

    // Panes
    static let sidebarRange: ClosedRange<CGFloat> = 200...320   // ideal 250
    static let inspectorRange: ClosedRange<CGFloat> = 260...480 // default 320
    static let inspectorDefaultWidth: CGFloat = 320
    static let sidebarIdealWidth: CGFloat = 250
    static let paneResizeHandleWidth: CGFloat = 12
    static func inlineInspectorRange(
        containerWidth: CGFloat,
        sidebarWidth: CGFloat,
        handleWidth: CGFloat = paneResizeHandleWidth
    ) -> ClosedRange<CGFloat> {
        let maximum = min(
            inspectorRange.upperBound,
            max(
                inspectorRange.lowerBound,
                containerWidth - sidebarWidth - contentMinWidth - handleWidth
            )
        )
        return inspectorRange.lowerBound...maximum
    }
    static let terminalMinWidth: CGFloat = 200                  // max is 50% of window
    static let terminalMaxFraction: CGFloat = 0.5

    /// Terminal drawer maximum: 50% of the window width (design part 5).
    static func terminalMaxWidth(windowWidth: CGFloat) -> CGFloat {
        max(terminalMinWidth, windowWidth * terminalMaxFraction)
    }
    static let contentMinWidth: CGFloat = 360

    // Window
    static let windowMinWidth: CGFloat = 900
    static let windowMinHeight: CGFloat = 600
}

/// Settings > Selection highlight corners. Options 8 / 12 / 16 / 20.
enum CornerStyle: String, CaseIterable, Codable, Sendable {
    case small, medium, large, extraLarge

    var fileRadius: CGFloat {
        switch self {
        case .small: 8
        case .medium: 12
        case .large: 16
        case .extraLarge: 20
        }
    }

    /// Folder highlights are always 4 pt larger than file highlights.
    var folderRadius: CGFloat { fileRadius + 4 }
}

/// Settings > Icon size. Scales icons and their cells across browser views.
enum CardSizePreset: String, CaseIterable, Codable, Sendable {
    case small, medium, large

    var scale: CGFloat {
        switch self {
        case .small: 1.0
        case .medium: 1.5
        case .large: 2.0
        }
    }

    var smaller: Self {
        switch self {
        case .small: .small
        case .medium: .small
        case .large: .medium
        }
    }

    var larger: Self {
        switch self {
        case .small: .medium
        case .medium: .large
        case .large: .large
        }
    }
}

/// Label position for icon view.
enum LabelPosition: String, CaseIterable, Codable, Sendable {
    case bottom, right
}

/// Background style for views.
enum BackgroundStyle: String, CaseIterable, Codable, Sendable {
    case `default`, colour, picture
}
