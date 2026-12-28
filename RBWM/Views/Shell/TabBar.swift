import SwiftUI

/// Hosts the single toolbar row.
struct TabBar: View {
    let toolbar: BrowserToolbar

    var body: some View {
        toolbar
            .frame(height: 60)
            .frame(maxWidth: .infinity)
    }
}

#if DEBUG
#Preview {
    let first = TabModel(location: PreviewFixtures.location, viewMode: .grid)
    let window = WindowModel(initialTab: first)
    TabBar(
        toolbar: BrowserToolbar(
            tab: first,
            window: window,
            onOpenSearchWindow: { _ in },
            onNewTab: {},
            tabSwitcher: BrowserTabSwitcher(
                window: window,
                onClose: { _ in },
                onReopen: {},
                onNewTab: {}
            ),
            processActivityHub: ProcessActivityHub(operationCenter: .shared, onManageRecovery: {}),
            optionsPanel: OptionsPanel(
                isShowing: .constant(true),
                window: window,
                tab: first,
                onUp: {},
                onHome: {},
                onRefresh: {},
                onNewFolder: {},
                onOpenFolderInTerminal: {},
                onOpenGit: {},
                openSearch: {}
            ),
            canGoBack: false,
            canGoForward: false,
            onBack: {},
            onForward: {}
        )
    )
    .frame(width: 600)
}
#endif
