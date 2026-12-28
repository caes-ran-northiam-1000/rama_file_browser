import SwiftUI

/// Small General-preferences card for the live search presentation preference.
struct SearchModeSettingsCard: View {
    @AppStorage("rbwm.search.mode") private var searchMode = SearchMode.external.rawValue

    var body: some View {
        SettingsCard(
            "Search experience",
            subtitle: "Choose where file searches open from the toolbar and Command–F.",
            symbol: "magnifyingglass"
        ) {
            SettingsRow(
                "Search mode",
                description: "Change this at any time; the active browser updates immediately."
            ) {
                Picker("Search mode", selection: $searchMode) {
                    ForEach(SearchMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
                .accessibilityIdentifier("settings.searchMode")
            }
            Text(SearchMode(rawValue: searchMode)?.explanation ?? SearchMode.external.explanation)
                .font(.system(size: 11))
                .foregroundStyle(Color.textSecondary)
                .rbwmAnimate(searchMode, using: RBWMMotion.disclosure)
        }
    }
}
