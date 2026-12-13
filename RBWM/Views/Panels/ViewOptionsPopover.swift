import SwiftUI

/// Appearance and visibility controls for the current window.
/// Inspired by Finder's View Options with enhanced customization.
struct ViewOptionsPopover: View {
    @Bindable var window: WindowModel
    @Bindable var tab: TabModel

    @State private var iconSizeValue: Double = 1.5

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // View Mode Section
                Section(header: sectionHeader("View Mode")) {
                    Picker("View Mode", selection: $tab.viewMode) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
                        Label("List", systemImage: "list.bullet").tag(ViewMode.list)
                        Label("Columns", systemImage: "rectangle.split.3x1").tag(ViewMode.columns)
                    }
                    .pickerStyle(.segmented)
                }

                Divider()

                // Grouping and Sorting Section
                Section(header: sectionHeader("Grouping and Sorting")) {
                    Picker("Sort by", selection: $tab.sortKey) {
                        ForEach(SortKey.allCases.filter { FeatureFlags.gitEnabled || $0 != .gitStatus }, id: \.self) { key in
                            Text(sortKeyTitle(for: key)).tag(key)
                        }
                    }
                    Toggle("Ascending", isOn: $tab.sortAscending)
                }

                Divider()

                // Icon and Grid Layout Section
                Section(header: sectionHeader("Icon and Grid Layout")) {
                    HStack {
                        Text("Icon size")
                        Spacer()
                        Picker("", selection: $window.cardSize) {
                            Text("Small").tag(CardSizePreset.small)
                            Text("Medium").tag(CardSizePreset.medium)
                            Text("Large").tag(CardSizePreset.large)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 160)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Grid spacing")
                            Spacer()
                            Text("\(Int(window.gridSpacing)) pt")
                                .foregroundStyle(.secondary)
                                .font(.system(.body, design: .monospaced))
                        }
                        Slider(value: $window.gridSpacing, in: 8...32, step: 4)
                    }
                }

                Divider()

                // Text and Labeling Section
                Section(header: sectionHeader("Text and Labeling")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Text size")
                            Spacer()
                            Text("\(Int(window.textSize)) pt")
                                .foregroundStyle(.secondary)
                                .font(.system(.body, design: .monospaced))
                        }
                        Slider(value: $window.textSize, in: 10...24, step: 1)
                    }

                    Picker("Label position", selection: $window.labelPosition) {
                        Label("Bottom", systemImage: "square").tag(LabelPosition.bottom)
                        Label("Right", systemImage: "rectangle").tag(LabelPosition.right)
                    }
                    .pickerStyle(.segmented)
                }

                Divider()

                // Display Options Section
                Section(header: sectionHeader("Display Options")) {
                    Toggle("Show item info", isOn: $window.showItemInfo)
                    Toggle("Show icon preview", isOn: $window.showIconPreview)
                    Toggle("Show hidden files", isOn: $window.showHidden)
                    Toggle("Show path bar", isOn: $window.showPathBar)
                }

                Divider()

                // Background Section
                Section(header: sectionHeader("Background")) {
                    Picker("Background", selection: $window.backgroundStyle) {
                        Text("Default").tag(BackgroundStyle.`default`)
                        Text("Colour").tag(BackgroundStyle.colour)
                        Text("Picture").tag(BackgroundStyle.picture)
                    }
                    .pickerStyle(.segmented)

                    if window.backgroundStyle == .colour {
                        HStack {
                            Text("Colour")
                            Spacer()
                            ColorPicker("", selection: Binding(
                                get: { Color(hex: window.backgroundColor) ?? .white },
                                set: { window.backgroundColor = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                }

                Divider()

                // Selection Highlight Section
                Section(header: sectionHeader("Selection Highlight")) {
                    Picker("Corner style", selection: $window.cornerStyle) {
                        Text("8 / 12 pt").tag(CornerStyle.small)
                        Text("12 / 16 pt").tag(CornerStyle.medium)
                        Text("16 / 20 pt").tag(CornerStyle.large)
                        Text("20 / 24 pt").tag(CornerStyle.extraLarge)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(16)
        }
        .frame(width: 320, height: 500)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(.headline, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.bottom, 4)
    }

    private func sortKeyTitle(for key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
        case .tags: "Tags"
        case .gitStatus: "Git Status"
        }
    }
}

// MARK: - Color Helpers

extension Color {
    init?(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let alpha, red, green, blue: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (alpha, red, green, blue) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (alpha, red, green, blue) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (alpha, red, green, blue) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            return nil
        }
        self.init(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            opacity: Double(alpha) / 255
        )
    }

    func toHex() -> String {
        #if os(macOS)
        let nsColor = NSColor(self)
        #else
        let nsColor = UIColor(self)
        #endif

        guard let components = nsColor.cgColor.components, components.count >= 3 else {
            return "#FFFFFF"
        }

        let redValue = Int(round(components[0] * 255))
        let greenValue = Int(round(components[1] * 255))
        let blueValue = Int(round(components[2] * 255))

        return String(format: "#%02X%02X%02X", redValue, greenValue, blueValue)
    }
}

#if DEBUG
#Preview {
    ViewOptionsPopover(
        window: WindowModel(initialTab: TabModel(location: PreviewFixtures.location, viewMode: .grid)),
        tab: TabModel(location: PreviewFixtures.location, viewMode: .grid)
    )
}
#endif
