import AppKit
import SwiftUI

struct GitWorkspaceWindow: Codable, Hashable {
    let root: URL

    init(root: URL) {
        self.root = root.standardizedFileURL
    }
}

enum GitWorkspacePresentation: String, CaseIterable, Identifiable {
    case inline
    case standalone

    var id: Self { self }

    var title: String {
        switch self {
        case .inline: "Inline panel"
        case .standalone: "Standalone window"
        }
    }

    var explanation: String {
        switch self {
        case .inline: "Keep Git inside the browser's inspector panel."
        case .standalone: "Open Git as a full, independent workspace window."
        }
    }
}

struct GitWorkspaceWindowRoot: View {
    let target: GitWorkspaceWindow

    var body: some View {
        GitPanel(folderURL: target.root, isStandalone: true)
            .frame(minWidth: 900, minHeight: 680)
            .background(Color.canvasBackground.ignoresSafeArea())
            .background {
                GitWindowTitleAccessor(title: "Git — \(target.root.lastPathComponent)")
                    .frame(width: 0, height: 0)
            }
            .rbwmAppearance()
    }
}

private struct GitWindowTitleAccessor: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> GitWindowTitleView {
        let view = GitWindowTitleView()
        view.title = title
        return view
    }

    func updateNSView(_ view: GitWindowTitleView, context: Context) {
        view.title = title
    }
}

private final class GitWindowTitleView: NSView {
    var title = "" {
        didSet { window?.title = title }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.title = title
    }
}
