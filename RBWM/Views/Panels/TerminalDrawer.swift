import AppKit
import SwiftTerm
import SwiftUI

/// Full VT/xterm terminal backed by SwiftTerm's local-process PTY host.
/// It supports raw key input, terminal resize, alternate-screen applications and ANSI output.
struct TerminalDrawer: View {
    let workingDirectory: URL?
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                Text("RBWM Terminal").rbwmFont(size: 17, weight: .semibold)
                Text("Local shell").rbwmFont(size: 12).foregroundStyle(.secondary)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Close terminal drawer")
            }
            .padding(8)
            Divider()
            SwiftTermHost(workingDirectory: workingDirectory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .accessibilityLabel("Interactive terminal")
        }
        .frame(minWidth: Metrics.terminalMinWidth, minHeight: 240)
    }
}

/// Creates and owns a SwiftTerm LocalProcessTerminalView. The NSView itself owns the PTY,
/// so native keyboard events, resize notifications and process lifecycle remain coordinated.
private struct SwiftTermHost: NSViewRepresentable {
    let workingDirectory: URL?

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let terminal = LocalProcessTerminalView(frame: .zero)
        let shell = FileManager.default.fileExists(atPath: "/bin/zsh") ? "/bin/zsh" : "/bin/bash"
        terminal.startProcess(
            executable: shell,
            args: ["-l"],
            currentDirectory: workingDirectory?.path
        )
        return terminal
    }

    func updateNSView(_ terminal: LocalProcessTerminalView, context: Context) {
        // A running foreground program must never receive an automatic `cd` command.
        // The shell starts in the folder active when the drawer is opened; users can cd freely.
    }

    static func dismantleNSView(_ terminal: LocalProcessTerminalView, coordinator: ()) {
        terminal.terminate()
    }
}

#if DEBUG
#Preview {
    TerminalDrawer(workingDirectory: PreviewFixtures.folderURL, onClose: {})
        .frame(width: 520, height: 520)
}
#endif
