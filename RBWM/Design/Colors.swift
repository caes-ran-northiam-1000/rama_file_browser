import SwiftUI

/// Semantic colors backed by Assets.xcassets/Colors (light and dark variants).
/// Values come from design part 3. Adjust them in the asset catalog after the M2 comparison (Q4).
extension Color {
    static let cardBackground = Color("cardBackground")
    static let cardHover = Color("cardHover")
    static let cardSelected = Color("cardSelected")
    static let textPrimary = Color("textPrimary")
    static let textSecondary = Color("textSecondary")
    static let themeAccent = Color("themeAccent")
    static let sidePanelBackground = Color("sidePanelBackground")
    static let searchAddressBackground = Color("searchAddressBackground")
    static let headerBackground = Color("headerBackground")
    static let tabStripBackground = Color.headerBackground
    static let canvasBackground = Color("canvasBackground")
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: Self { self }

    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "System"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}

private struct AppAppearanceModifier: ViewModifier {
    @AppStorage("rbwm.appearance") private var appearanceRawValue = AppAppearance.dark.rawValue

    func body(content: Content) -> some View {
        let appearance = AppAppearance(rawValue: appearanceRawValue) ?? .dark
        content.preferredColorScheme(appearance.colorScheme)
    }
}

extension View {
    func rbwmAppearance() -> some View {
        modifier(AppAppearanceModifier())
    }
}
