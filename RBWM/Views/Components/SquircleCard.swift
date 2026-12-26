import SwiftUI

/// Squircle card background (design part 3). Continuous corners, never a circular arc (brief §1.2).
/// Selection and hover use the shared neutral-gray palette.
struct SquircleCard: ViewModifier {
    let radius: CGFloat
    let isSelected: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(fill, in: shape)
            .rbwmAnimate("\(isSelected)|\(isHovered)", using: isSelected ? RBWMMotion.selection : RBWMMotion.hover)
            .overlay {
                if isSelected {
                    shape.strokeBorder(Color.themeAccent.opacity(0.9), lineWidth: 1.5)
                }
            }
            .contentShape(shape)
    }

    private var fill: Color {
        if isSelected { return Color.cardSelected }
        if isHovered { return Color.cardHover }
        return Color.cardBackground
    }
}

extension View {
    /// Applies the squircle card background and hit shape.
    func squircleCard(radius: CGFloat, isSelected: Bool, isHovered: Bool) -> some View {
        modifier(SquircleCard(radius: radius, isSelected: isSelected, isHovered: isHovered))
    }

    /// Highlights only the icon and label instead of drawing an enclosing card.
    func iconItemHighlight(isSelected: Bool, isHovered: Bool, radius: CGFloat) -> some View {
        modifier(IconItemHighlight(isSelected: isSelected, isHovered: isHovered, radius: radius))
    }
}

private struct IconItemHighlight: ViewModifier {
    let isSelected: Bool
    let isHovered: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(6)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .rbwmAnimate("\(isSelected)|\(isHovered)", using: isSelected ? RBWMMotion.selection : RBWMMotion.hover)
    }

    private var fill: Color {
        if isSelected { return Color.cardSelected }
        if isHovered { return Color.cardHover }
        return .clear
    }
}

#if DEBUG
#Preview {
    VStack(spacing: 12) {
        Text("Default").padding(20).squircleCard(radius: 12, isSelected: false, isHovered: false)
        Text("Hovered").padding(20).squircleCard(radius: 12, isSelected: false, isHovered: true)
        Text("Selected").foregroundStyle(Color.textPrimary).padding(20)
            .squircleCard(radius: 12, isSelected: true, isHovered: false)
    }
    .padding()
}
#endif
