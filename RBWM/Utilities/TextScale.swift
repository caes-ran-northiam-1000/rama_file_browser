import SwiftUI

private struct RBWMTextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var rbwmTextScale: CGFloat {
        get { self[RBWMTextScaleKey.self] }
        set { self[RBWMTextScaleKey.self] = newValue }
    }
}
