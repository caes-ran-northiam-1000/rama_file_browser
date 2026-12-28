import SwiftUI

/// Shared motion language for the browser and its independent workspaces.
/// Motion is short, directional and tied to meaningful state changes.
enum RBWMMotion {
    static let selection = Animation.easeInOut(duration: 0.16)
    static let hover = Animation.easeOut(duration: 0.14)
    static let content = Animation.easeInOut(duration: 0.22)
    static let disclosure = Animation.easeInOut(duration: 0.19)
    static let panel = Animation.spring(response: 0.34, dampingFraction: 0.88)
    static let feedback = Animation.spring(response: 0.28, dampingFraction: 0.86)
    static let reveal = Animation.spring(response: 0.42, dampingFraction: 0.9)
    static let navigation = Animation.spring(response: 0.38, dampingFraction: 0.9)
    static let surface = Animation.easeOut(duration: 0.16)

    static func staggerDelay(_ index: Int) -> Double {
        Double(min(max(index, 0), 8)) * 0.035
    }
}

private struct RBWMAnimatedValue<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let value: Value
    let animation: Animation

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

private struct RBWMSurfaceMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion || !isHovered ? 1 : 1.008)
            .shadow(
                color: Color.black.opacity(reduceMotion || !isHovered ? 0 : 0.07),
                radius: isHovered ? 10 : 0,
                x: 0,
                y: isHovered ? 4 : 0
            )
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : RBWMMotion.surface, value: isHovered)
    }
}

private struct RBWMRevealMotion: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(hasAppeared || reduceMotion ? 1 : 0)
            .offset(y: hasAppeared || reduceMotion ? 0 : 7)
            .onAppear {
                guard !hasAppeared else { return }
                if reduceMotion {
                    hasAppeared = true
                } else {
                    withAnimation(RBWMMotion.reveal.delay(delay)) {
                        hasAppeared = true
                    }
                }
            }
    }
}

extension View {
    /// Animates a view only when its meaningful state value changes.
    /// The system Reduce Motion preference always takes precedence.
    func rbwmAnimate<Value: Equatable>(
        _ value: Value,
        using animation: Animation = RBWMMotion.content
    ) -> some View {
        modifier(RBWMAnimatedValue(value: value, animation: animation))
    }

    /// Adds a restrained lift to interactive surfaces without changing their layout.
    func rbwmSurfaceMotion() -> some View {
        modifier(RBWMSurfaceMotion())
    }

    /// Reveals a surface with a small vertical settle. Reduce Motion disables travel.
    func rbwmReveal(delay: Double = 0) -> some View {
        modifier(RBWMRevealMotion(delay: delay))
    }
}
