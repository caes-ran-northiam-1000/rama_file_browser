import SwiftUI
import AppKit

/// Empty, failed and permission states for a folder (brief §11 M1, §15).
struct EmptyStateView: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var secondaryActionTitle: String?
    var secondaryAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .rbwmFont(size: 17, weight: .semibold)
                .foregroundStyle(Color.textPrimary)
            Text(message)
                .rbwmFont(size: 14)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
            HStack {
                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                }
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(maxWidth: 360)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    /// Opens System Settings at Privacy & Security (brief §7).
    static func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}

#if DEBUG
#Preview {
    EmptyStateView(
        title: "Folder unavailable",
        message: FileSystemError.permissionDenied(PreviewFixtures.folderURL).userMessage,
        actionTitle: "Open System Settings",
        action: EmptyStateView.openPrivacySettings
    )
    .frame(width: 480, height: 240)
}
#endif
