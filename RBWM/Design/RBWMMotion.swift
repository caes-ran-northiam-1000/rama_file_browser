import SwiftUI

/// Shared motion language for the browser and its independent workspaces.
/// Motion is short, directional and tied to meaningful state changes.
enum RBWMMotion {
    // Keep these constants for call-site compatibility, but remove perceptible motion.
    static let selection = Animation.linear(duration: 0)
    static let hover = Animation.linear(duration: 0)
    static let content = Animation.linear(duration: 0)
    static let disclosure = Animation.linear(duration: 0)
    static let panel = Animation.linear(duration: 0)
    static let feedback = Animation.linear(duration: 0)
    static let reveal = Animation.linear(duration: 0)
    static let navigation = Animation.linear(duration: 0)
    static let surface = Animation.linear(duration: 0)

    static func staggerDelay(_ index: Int) -> Double {
        0
    }
}

private struct RBWMAnimatedValue<Value: Equatable>: ViewModifier {
    let value: Value
    let animation: Animation

    func body(content: Content) -> some View {
        content
    }
}

private struct RBWMSurfaceMotion: ViewModifier {
    func body(content: Content) -> some View {
        content
    }
}

private struct RBWMRevealMotion: ViewModifier {
    let delay: Double

    func body(content: Content) -> some View {
        content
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
