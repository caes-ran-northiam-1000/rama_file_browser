import SwiftUI

/// Shared motion language for browser interactions. Durations stay short so motion
/// clarifies state changes without delaying file-browsing work.
enum RBWMMotion {
    static let selection = Animation.easeInOut(duration: 0.16)
    static let hover = Animation.easeOut(duration: 0.12)
    static let content = Animation.easeInOut(duration: 0.20)
    static let disclosure = Animation.easeInOut(duration: 0.18)
    static let panel = Animation.spring(response: 0.32, dampingFraction: 0.88)
    static let feedback = Animation.spring(response: 0.26, dampingFraction: 0.86)
}

private struct RBWMAnimatedValue<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let value: Value
    let animation: Animation

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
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
}
