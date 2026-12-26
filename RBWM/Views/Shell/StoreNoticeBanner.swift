import SwiftUI

/// Shows a one-line notice when saved data was reset (brief §14). Hidden when there is no notice.
struct StoreNoticeBanner: View {
    let message: String?
    var onExportRecovery: (() -> Void)?
    @State private var dismissed = false

    var body: some View {
        Group {
            if let message, !dismissed {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    if let onExportRecovery {
                        Button("Save Recovery Copy", action: onExportRecovery)
                            .font(.caption)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("store.notice.exportRecovery")
                    }
                    Button {
                        dismissed = true
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss notice")
                }
                .padding(8)
                .background(Color.cardHover)
                .accessibilityElement(children: .contain)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .rbwmAnimate("\(message ?? "")|\(dismissed)", using: RBWMMotion.feedback)
        .onChange(of: message) { _, _ in
            dismissed = false
        }
    }
}

#if DEBUG
#Preview {
    StoreNoticeBanner(message: PersistenceStore.resetNotice)
        .frame(width: 480)
}
#endif
