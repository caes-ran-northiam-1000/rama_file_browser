import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Appearance and visibility controls for the current window.
/// Inspired by Finder's View Options with enhanced customization.
struct ViewOptionsPopover: View {
    @Bindable var window: WindowModel
    @Bindable var tab: TabModel
    @Binding var isPresented: Bool
    @Environment(\.rbwmFontFace) private var fontFace

    @State private var backgroundImageError: String?

    private let panelWidth: CGFloat = 400
    private let panelHeight: CGFloat = 560
    private let panelRadius: CGFloat = 18
    private let panelPadding: CGFloat = 6

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                    Text("View Options")
                        .font(MainFontCatalog.font(faceName: fontFace, size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                    Button {
                        isPresented = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.textSecondary)
                            .frame(width: 27, height: 27)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close view options")
                    .accessibilityIdentifier("viewOptions.close")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)

                sectionHeader("Layout")
                row {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("View mode", systemImage: "square.grid.2x2")
                            .font(MainFontCatalog.font(faceName: fontFace, size: 13, weight: .medium))
                        Picker("View mode", selection: $tab.viewMode) {
                            Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
                            Label("List", systemImage: "list.bullet").tag(ViewMode.list)
                            Label("Columns", systemImage: "rectangle.split.3x1").tag(ViewMode.columns)
                            Label("Gallery", systemImage: "rectangle.stack").tag(ViewMode.gallery)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                row {
                    HStack {
                        Label("Sort by", systemImage: "arrow.up.arrow.down")
                        Spacer(minLength: 8)
                        Picker("Sort by", selection: $tab.sortKey) {
                            ForEach(SortKey.allCases.filter { FeatureFlags.gitEnabled || $0 != .gitStatus }, id: \.self) { key in
                                Text(sortKeyTitle(for: key)).tag(key)
                            }
                        }
                        .frame(width: 190)
                    }
                }
                row {
                    Toggle("Ascending", isOn: $tab.sortAscending)
                }

                sectionHeader("Grid and Text")
                row {
                    HStack {
                        Label("Icon size", systemImage: "square.grid.2x2")
                        Spacer(minLength: 8)
                        Picker("Icon size", selection: $window.cardSize) {
                            Text("Small").tag(CardSizePreset.small)
                            Text("Medium").tag(CardSizePreset.medium)
                            Text("Large").tag(CardSizePreset.large)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                    }
                }
                row {
                    HStack(spacing: 10) {
                        Text("Grid spacing")
                        Slider(value: $window.gridSpacing, in: 8...32, step: 4)
                        Text("\(Int(window.gridSpacing)) pt")
                            .foregroundStyle(.secondary)
                            .font(.system(.body, design: .monospaced))
                    }
                }
                row {
                    HStack(spacing: 10) {
                        Text("Text size")
                        Slider(value: $window.textSize, in: 10...24, step: 1)
                        Text("\(Int(window.textSize)) pt")
                            .foregroundStyle(.secondary)
                            .font(.system(.body, design: .monospaced))
                    }
                }
                row {
                    HStack {
                        Label("Label position", systemImage: "text.alignleft")
                        Spacer(minLength: 8)
                        Picker("Label position", selection: $window.labelPosition) {
                            Text("Bottom").tag(LabelPosition.bottom)
                            Text("Right").tag(LabelPosition.right)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                    }
                }

                sectionHeader("Display")
                row {
                    Toggle("Show item info", isOn: $window.showItemInfo)
                }
                row {
                    Toggle("Show icon preview", isOn: $window.showIconPreview)
                        .disabled(!FeatureFlags.thumbnailsEnabled)
                        .help(FeatureFlags.thumbnailsEnabled ? "Use Quick Look thumbnails for files in Grid view" : "Quick Look thumbnails are disabled")
                }
                row {
                    Toggle("Show hidden files", isOn: $window.showHidden)
                }
                row {
                    Toggle("Show path bar", isOn: $window.showPathBar)
                }

                sectionHeader("Background")
                row {
                    Picker("Background", selection: $window.backgroundStyle) {
                        Text("Default").tag(BackgroundStyle.`default`)
                        Text("Colour").tag(BackgroundStyle.colour)
                        Text("Picture").tag(BackgroundStyle.picture)
                    }
                    .pickerStyle(.segmented)
                }
                if window.backgroundStyle == .colour {
                    row {
                        HStack {
                            Text("Colour")
                            Spacer()
                            ColorPicker("Background colour", selection: Binding(
                                get: { Color(hex: window.backgroundColor) ?? .white },
                                set: { window.backgroundColor = $0.toHex() }
                            ))
                            .labelsHidden()
                        }
                    }
                }
                if window.backgroundStyle == .picture {
                    row {
                        HStack {
                            Text(window.backgroundImagePath.map {
                                URL(fileURLWithPath: $0).lastPathComponent
                            } ?? "No image selected")
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Button("Choose Image", action: chooseBackgroundImage)
                            if window.backgroundImagePath != nil {
                                Button("Remove") {
                                    window.backgroundImagePath = nil
                                    window.backgroundStyle = .`default`
                                }
                            }
                        }
                    }
                }

                sectionHeader("Selection")
                row {
                    HStack {
                        Label("Corner style", systemImage: "circle.dashed")
                        Spacer(minLength: 8)
                        Picker("Corner style", selection: $window.cornerStyle) {
                            Text("Small").tag(CornerStyle.small)
                            Text("Medium").tag(CornerStyle.medium)
                            Text("Large").tag(CornerStyle.large)
                            Text("Extra").tag(CornerStyle.extraLarge)
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            .padding(8)
        }
        .frame(width: panelWidth - panelPadding * 2, height: panelHeight - panelPadding * 2)
        .padding(panelPadding)
        .background(Color.cardBackground, in: panelShape)
        .overlay(panelShape.strokeBorder(Color.primary.opacity(0.09), lineWidth: 1))
        .clipShape(panelShape)
        .shadow(color: .black.opacity(0.24), radius: 22, x: 0, y: 9)
        .alert("Unable to Set Background Image", isPresented: Binding(
            get: { backgroundImageError != nil },
            set: { if !$0 { backgroundImageError = nil } }
        )) {
            Button("OK", role: .cancel) { backgroundImageError = nil }
        } message: {
            Text(backgroundImageError ?? "")
        }
    }

    @MainActor
    private func chooseBackgroundImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let source = panel.url else { return }

        let accessed = source.startAccessingSecurityScopedResource()
        defer {
            if accessed { source.stopAccessingSecurityScopedResource() }
        }
        guard NSImage(contentsOf: source) != nil else {
            backgroundImageError = "The selected file could not be read as an image."
            return
        }

        do {
            let fileManager = FileManager.default
            let applicationSupport = try fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let backgroundDirectory = applicationSupport
                .appendingPathComponent("Rama File Browser", isDirectory: true)
                .appendingPathComponent("Backgrounds", isDirectory: true)
            try fileManager.createDirectory(at: backgroundDirectory, withIntermediateDirectories: true)

            var destination = backgroundDirectory.appendingPathComponent(UUID().uuidString)
            if !source.pathExtension.isEmpty {
                destination.appendPathExtension(source.pathExtension)
            }
            try fileManager.copyItem(at: source, to: destination)
            window.backgroundImagePath = destination.path
            window.backgroundStyle = .picture
        } catch {
            backgroundImageError = error.localizedDescription
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(MainFontCatalog.font(faceName: fontFace, size: 11, weight: .semibold))
            .foregroundStyle(Color.textSecondary)
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 3)
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ViewOptionsFormRow<Content> {
            content()
        }
    }

    private func sortKeyTitle(for key: SortKey) -> String {
        switch key {
        case .name: "Name"
        case .dateModified: "Date Modified"
        case .size: "Size"
        case .kind: "Kind"
        case .gitStatus: "Git Status"
        }
    }
}

private struct ViewOptionsFormRow<Content: View>: View {
    let content: Content
    @State private var isHovered = false

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.09) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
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
                let components = NSColor(self).usingColorSpace(.deviceRGB)?.cgColor.components
        #else
                let components = UIColor(self).cgColor.components
        #endif

                guard let components, components.count >= 3 else {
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
        tab: TabModel(location: PreviewFixtures.location, viewMode: .grid),
        isPresented: .constant(true)
    )
}
#endif
