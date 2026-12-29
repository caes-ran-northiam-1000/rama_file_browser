import AppKit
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

private struct RBWMFontFaceKey: EnvironmentKey {
    static let defaultValue = MainFontCatalog.systemRegularFace
}

extension EnvironmentValues {
    var rbwmFontFace: String {
        get { self[RBWMFontFaceKey.self] }
        set { self[RBWMFontFaceKey.self] = newValue }
    }
}

private struct RBWMAppFontModifier: ViewModifier {
    @Environment(\.rbwmFontFace) private var fontFace
    @Environment(\.rbwmTextScale) private var textScale
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(MainFontCatalog.font(faceName: fontFace, size: size * textScale, weight: weight))
    }
}

private struct RBWMAppTypographyModifier: ViewModifier {
    @AppStorage("rbwm.mainFontFace") private var fontFace = MainFontCatalog.systemRegularFace
    @AppStorage("rbwm.textSize") private var textSizeRaw = TextSize.medium.rawValue

    func body(content: Content) -> some View {
        let scale = TextSize(rawValue: textSizeRaw)?.scale ?? 1
        content
            .environment(\.rbwmFontFace, fontFace)
            .environment(\.rbwmTextScale, scale)
            .environment(\.font, MainFontCatalog.font(faceName: fontFace, size: 13 * scale))
    }
}

extension View {
    func rbwmFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(RBWMAppFontModifier(size: size, weight: weight))
    }

    func rbwmAppTypography() -> some View {
        modifier(RBWMAppTypographyModifier())
    }
}

struct MainFontFaceOption: Identifiable, Hashable {
    let postScriptName: String
    let displayName: String

    var id: String { postScriptName }
}

enum MainFontCatalog {
    static let systemFamily = "System"
    static let systemRegularFace = "system:regular"

    static let availableFamilies = NSFontManager.shared.availableFontFamilies
        .filter { $0 != systemFamily }
        .sorted()

    static func faces(for family: String) -> [MainFontFaceOption] {
        if family == systemFamily {
            return [
                ("system:ultraLight", "Ultra Light"),
                ("system:thin", "Thin"),
                ("system:light", "Light"),
                (systemRegularFace, "Regular"),
                ("system:medium", "Medium"),
                ("system:semibold", "Semibold"),
                ("system:bold", "Bold"),
                ("system:heavy", "Heavy"),
                ("system:black", "Black")
            ].map { MainFontFaceOption(postScriptName: $0.0, displayName: $0.1) }
        }

        return (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? [])
            .compactMap { member in
                guard let postScriptName = member.first as? String else { return nil }
                let displayName = member.count > 1 ? member[1] as? String ?? postScriptName : postScriptName
                return MainFontFaceOption(postScriptName: postScriptName, displayName: displayName)
            }
    }

    static func font(faceName: String, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard faceName.hasPrefix("system:") else {
            let selectedFont = Font.custom(faceName, size: size)
            return weight == .regular ? selectedFont : selectedFont.weight(weight)
        }

        let selectedWeight = weight == .regular ? systemWeight(for: faceName) : weight
        return .system(size: size, weight: selectedWeight)
    }

    private static func systemWeight(for faceName: String) -> Font.Weight {
        switch faceName {
        case "system:ultraLight": .ultraLight
        case "system:thin": .thin
        case "system:light": .light
        case "system:medium": .medium
        case "system:semibold": .semibold
        case "system:bold": .bold
        case "system:heavy": .heavy
        case "system:black": .black
        default: .regular
        }
    }
}
