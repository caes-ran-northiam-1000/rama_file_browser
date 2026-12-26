import AppKit
import SwiftUI

@MainActor
struct GitHubConnectionSettings: View {
    @State private var connection: GitHubConnection?
    @State private var deviceAuthorization: GitHubDeviceAuthorization?
    @State private var connectionTask: Task<Void, Never>?
    @State private var isConnecting = false
    @State private var message: String?
    @State private var isMessageError = false

    private let service = GitHubOAuthService()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GitHub HTTPS remotes")
                .font(.headline)

            if connection != nil {
                HStack {
                    Label("Connected to GitHub", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.textPrimary)
                    Spacer()
                    Button("Disconnect", role: .destructive, action: disconnect)
                        .disabled(isConnecting)
                }
            } else {
                Button("Connect GitHub", action: connect)
                    .disabled(isConnecting)
            }

            Text(
                "Authorizes public repositories only. The token is stored in this Mac's Keychain and is used only for GitHub HTTPS pull and push. " +
                "Device Flow must be enabled in the GitHub OAuth App settings. Disconnect removes the local token; revoke the OAuth grant in GitHub settings to invalidate it."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)

            if let deviceAuthorization {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Enter this code on GitHub:")
                        .font(.footnote)
                    Text(deviceAuthorization.userCode)
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("github.deviceCode")
                    HStack {
                        Button("Open GitHub") {
                            if !NSWorkspace.shared.open(deviceAuthorization.verificationURL) {
                                message = "Could not open GitHub. Visit \(deviceAuthorization.verificationURL.absoluteString) manually."
                            }
                        }
                        Button("Cancel", role: .cancel, action: cancelConnection)
                    }
                }
                .padding(10)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if isConnecting {
                ProgressView("Waiting for GitHub authorization…")
                    .controlSize(.small)
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(isMessageError ? .red : .secondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: loadConnection)
    }

    private func loadConnection() {
        do {
            connection = try GitHubCredentialStore.currentConnection()
        } catch {
            message = error.localizedDescription
            isMessageError = true
        }
    }

    private func connect() {
        guard connectionTask == nil else { return }
        isConnecting = true
        message = nil
        isMessageError = false
        connectionTask = Task {
            defer {
                isConnecting = false
                connectionTask = nil
            }
            do {
                let authorization = try await service.requestDeviceAuthorization()
                deviceAuthorization = authorization
                connection = try await service.authorize(authorization)
                deviceAuthorization = nil
                message = "GitHub connection is ready for public HTTPS remotes."
                isMessageError = false
            } catch is CancellationError {
                deviceAuthorization = nil
            } catch {
                deviceAuthorization = nil
                message = error.localizedDescription
                isMessageError = true
            }
        }
    }

    private func cancelConnection() {
        connectionTask?.cancel()
        deviceAuthorization = nil
        isConnecting = false
    }

    private func disconnect() {
        do {
            try GitHubCredentialStore.remove()
            connection = nil
            message = "The credential was removed from this Mac. Revoke the OAuth grant in GitHub settings to invalidate it."
            isMessageError = false
        } catch {
            message = error.localizedDescription
            isMessageError = true
        }
    }
}
