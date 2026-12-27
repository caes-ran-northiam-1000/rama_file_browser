import SwiftUI

/// Read-only SFTP browser backed by the user's existing OpenSSH configuration and agent.
struct RemoteBrowserPanel: View {
    @State private var host = ""
    @State private var remotePath = "."
    @State private var provider: SFTPReadOnlyProvider?
    @State private var entries: [RemoteDirectoryEntry] = []
    @State private var selectedEntry: RemoteDirectoryEntry?
    @State private var nextPageToken: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let provider {
                browser(provider)
            } else {
                connectionForm
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remote SFTP").font(.headline)
                Text("Read-only browsing through OpenSSH")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            Spacer()
            if provider != nil {
                Button("Disconnect", systemImage: "xmark.circle") {
                    Task { await disconnect() }
                }
            }
        }
    }

    private var connectionForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("SSH host alias or user@host", text: $host)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await connect() } }
                .accessibilityIdentifier("remote.host")
            Button("Connect", systemImage: "network") {
                Task { await connect() }
            }
            .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
            Text("Authentication uses your existing SSH config, identity files and agent. The app does not collect passwords or private keys.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    private func browser(_ activeProvider: SFTPReadOnlyProvider) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            pathControls(using: activeProvider)
            connectionSummary(using: activeProvider)
            if isLoading { ProgressView() }
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            entryList(using: activeProvider)
            selectedEntryDetails
            paginationControls(using: activeProvider)
            readOnlyNotice
        }
    }

    private func pathControls(using activeProvider: SFTPReadOnlyProvider) -> some View {
        HStack(spacing: 6) {
            TextField("Remote path", text: $remotePath)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await loadDirectory(remotePath, using: activeProvider) } }
            Button("Go") {
                Task { await loadDirectory(remotePath, using: activeProvider) }
            }
            .disabled(isLoading)
            Button("Up", systemImage: "arrow.up") {
                Task { await openParent(using: activeProvider) }
            }
            .disabled(isLoading || remotePath == "." || remotePath == "/")
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { await loadDirectory(remotePath, using: activeProvider) }
            }
            .disabled(isLoading)
            Button("Cancel", systemImage: "stop") {
                Task { await cancelRequest(using: activeProvider) }
            }
            .disabled(!isLoading)
        }
    }

    private func connectionSummary(using activeProvider: SFTPReadOnlyProvider) -> some View {
        HStack {
            Text(activeProvider.host)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.textSecondary)
            Spacer()
            Text(remotePath)
                .font(.caption.monospaced())
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
        }
    }

    private func entryList(using activeProvider: SFTPReadOnlyProvider) -> some View {
        List(entries) { entry in
            Button {
                Task { await select(entry, using: activeProvider) }
            } label: {
                RemoteDirectoryEntryRow(entry: entry)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.name + ", " + entry.kind.rawValue)
        }
        .listStyle(.inset)
    }

    @ViewBuilder
    private var selectedEntryDetails: some View {
        if let selectedEntry {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedEntry.name).font(.subheadline.weight(.semibold))
                Text(selectedEntry.path).font(.caption).foregroundStyle(Color.textSecondary)
                Text(selectedEntry.permissions ?? "Permissions unavailable")
                    .font(.caption2.monospaced()).foregroundStyle(Color.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func paginationControls(using activeProvider: SFTPReadOnlyProvider) -> some View {
        if nextPageToken != nil {
            Button("Load More") {
                Task { await loadMore(using: activeProvider) }
            }
            .disabled(isLoading)
        }
    }

    private var readOnlyNotice: some View {
        Text("This provider is read-only. Upload, download, rename and delete are not available.")
            .font(.caption2).foregroundStyle(Color.textSecondary)
    }

    @MainActor
    private func connect() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let connected = try SFTPReadOnlyProvider(host: host)
            provider = connected
            await loadDirectory(".", using: connected)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadDirectory(
        _ path: String,
        using activeProvider: SFTPReadOnlyProvider
    ) async {
        isLoading = true
        errorMessage = nil
        selectedEntry = nil
        defer { isLoading = false }
        do {
            let page = try await activeProvider.list(path: path, pageToken: nil, pageSize: 200)
            entries = page.entries
            nextPageToken = page.nextPageToken
            remotePath = path
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadMore(using activeProvider: SFTPReadOnlyProvider) async {
        guard let nextPageToken else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await activeProvider.list(
                path: remotePath,
                pageToken: nextPageToken,
                pageSize: 200
            )
            entries.append(contentsOf: page.entries)
            self.nextPageToken = page.nextPageToken
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func select(_ entry: RemoteDirectoryEntry, using activeProvider: SFTPReadOnlyProvider) async {
        if entry.kind == .directory {
            await loadDirectory(entry.path, using: activeProvider)
        } else {
            selectedEntry = entry
        }
    }

    @MainActor
    private func openParent(using activeProvider: SFTPReadOnlyProvider) async {
        let parent = (remotePath as NSString).deletingLastPathComponent
        await loadDirectory(parent.isEmpty ? "." : parent, using: activeProvider)
    }

    @MainActor
    private func cancelRequest(using activeProvider: SFTPReadOnlyProvider) async {
        await activeProvider.cancelAll()
        isLoading = false
    }

    @MainActor
    private func disconnect() async {
        if let provider { await provider.cancelAll() }
        provider = nil
        entries = []
        selectedEntry = nil
        nextPageToken = nil
        remotePath = "."
        errorMessage = nil
    }

    private func icon(for kind: RemoteEntryKind) -> String {
        switch kind {
        case .directory: "folder"
        case .file: "doc"
        case .symbolicLink: "link"
        case .unknown: "questionmark.circle"
        }
    }
}

private struct RemoteDirectoryEntryRow: View {
    let entry: RemoteDirectoryEntry

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(Color.textSecondary)
            Text(entry.name).lineLimit(1)
            Spacer()
            if let size = entry.size {
                Text(ByteFormat.string(from: Int64(min(size, UInt64(Int64.max)))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
            }
            if let permissions = entry.permissions {
                Text(permissions)
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch entry.kind {
        case .directory: "folder"
        case .file: "doc"
        case .symbolicLink: "link"
        case .unknown: "questionmark.circle"
        }
    }
}
