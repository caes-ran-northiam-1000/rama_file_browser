import SwiftUI

/// Appearance and visibility controls for the current window.
struct ViewOptionsPopover: View {
    @Bindable var window: WindowModel

    var body: some View {
        Form {
            Picker("Icon size", selection: $window.cardSize) {
                Text("Small").tag(CardSizePreset.small)
                Text("Medium").tag(CardSizePreset.medium)
                Text("Large").tag(CardSizePreset.large)
            }
            Picker("Selection highlight corners", selection: $window.cornerStyle) {
                Text("8 / 12 pt").tag(CornerStyle.small)
                Text("12 / 16 pt").tag(CornerStyle.medium)
                Text("16 / 20 pt").tag(CornerStyle.large)
                Text("20 / 24 pt").tag(CornerStyle.extraLarge)
            }
            Divider()
            Toggle("Show hidden files", isOn: $window.showHidden)
            Toggle("Show path bar", isOn: $window.showPathBar)
        }
        .padding(14)
        .frame(width: 260)
    }
}

#if DEBUG
#Preview {
    ViewOptionsPopover(window: WindowModel(initialTab: TabModel(location: PreviewFixtures.location, viewMode: .grid)))
}
#endif
