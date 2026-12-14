import SwiftUI

/// Semantic colors backed by Assets.xcassets/Colors (light and dark variants).
/// Values come from design part 3. Adjust them in the asset catalog after the M2 comparison (Q4).
extension Color {
    static let cardBackground = Color("cardBackground")
    static let cardHover = Color("cardHover")
    static let cardSelected = Color("cardSelected")
    static let textPrimary = Color("textPrimary")
    static let textSecondary = Color("textSecondary")
    static let sidePanelBackground = Color("sidePanelBackground")
    static let searchAddressBackground = Color("searchAddressBackground")
}
