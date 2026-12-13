import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ActivityHistoryView: View {
    let entries: [ActivityEntry]
    let onClear: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selectedKind: ActivityEntry.Kind?
    @State private var isClearConfirmationPresented = false
    @State private var exportError: String?
    @State private var isExportErrorPresented = false

    private var filteredEntries: [ActivityEntry] {
        entries.filter { entry in
            let matchesKind = selectedKind == nil || entry.kind == selectedKind
            let haystack = [entry.text, entry.location, entry.details]
                .compactMap { $0 }
                .joined(separator: " ")
            let matchesText = searchText.isEmpty
                || haystack.localizedCaseInsensitiveContains(searchText)
            return matchesKind && matchesText
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Activity History").font(.title2.weight(.semibold))
                    Text("\(entries.count) stored events · newest first")
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
                Spacer()
                Button("Done", action: { dismiss() })
                    .keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 8) {
                TextField("Filter activity", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("activity.search")
                Picker("Type", selection: $selectedKind) {
                    Text("All types").tag(nil as ActivityEntry.Kind?)
                    ForEach(ActivityEntry.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind as ActivityEntry.Kind?)
                    }
                }
                .frame(width: 180)
                .accessibilityIdentifier("activity.kindFilter")
            }
            HStack {
                Text("\(filteredEntries.count) matching events")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                Button("Export CSV", action: exportCSV)
                    .accessibilityIdentifier("activity.export")
                Button("Clear History", role: .destructive) {
                    isClearConfirmationPresented = true
                }
                .disabled(entries.isEmpty)
                .accessibilityIdentifier("activity.clear")
            }
            Divider()
            if filteredEntries.isEmpty {
                EmptyStateView(
                    title: entries.isEmpty ? "No activity yet" : "No matching events",
                    message: entries.isEmpty
                        ? "Actions in this window will appear here."
                        : "Try another search or activity type."
                )
            } else {
                List(filteredEntries) { entry in
                    activityRow(entry)
                        .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
        .padding(16)
        .frame(minWidth: 700, minHeight: 560)
        .confirmationDialog(
            "Clear all activity history?",
            isPresented: $isClearConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive, action: onClear)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the locally stored activity entries. It does not change files.")
        }
        .alert("Export Activity", isPresented: $isExportErrorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportError ?? "Activity history could not be exported.")
        }
    }

    private func activityRow(_ entry: ActivityEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(entry.kind.title)
                    .font(.caption.weight(.semibold))
                Text(entry.text).font(.callout)
                Spacer(minLength: 0)
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
            }
            if let location = entry.location {
                Text(location)
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            if let details = entry.details, !details.isEmpty {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(3)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity.entry.\(entry.id.uuidString)")
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "RBWM-activity.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let rows = [["Date", "Type", "Action", "Location", "Details"]]
            + filteredEntries.map { entry in
                [
                    entry.date.ISO8601Format(),
                    entry.kind.rawValue,
                    entry.text,
                    entry.location ?? "",
                    entry.details ?? ""
                ]
            }
        let csv = rows.map { $0.map(Self.csvField).joined(separator: ",") }.joined(separator: "\n") + "\n"
        do {
            try csv.write(to: destination, atomically: true, encoding: .utf8)
        } catch {
            exportError = error.localizedDescription
            isExportErrorPresented = true
        }
    }

    private static func csvField(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}

#if DEBUG
#Preview {
    ActivityHistoryView(entries: [], onClear: {})
}
#endif
