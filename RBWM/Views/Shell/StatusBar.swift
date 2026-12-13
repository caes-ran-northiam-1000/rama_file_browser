import SwiftUI

/// Status bar (design part 2, brief §9.7). Free space is read off the main thread.
struct StatusBar: View {
    let selected: [FileItem]
    let folder: URL?

    @State private var freeSpace: Int64?

    var body: some View {
        HStack(spacing: 12) {
            Text(summary)
                .font(.caption)
                .foregroundStyle(Color.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .task(id: folder) {
            freeSpace = await Self.loadFreeSpace(folder)
        }
    }

    private var summary: String {
        let count = selected.count
        var parts = [count == 0 ? "No selection" : "\(count) item\(count == 1 ? "" : "s") selected"]
        let total = selected.compactMap(\.size).reduce(Int64(0), +)
        if total > 0 { parts.append(ByteFormat.string(from: total)) }
        if let freeSpace { parts.append("\(ByteFormat.string(from: freeSpace)) available") }
        return parts.joined(separator: "  |  ")
    }

    /// Free space is informational. If it can't be read, the bar simply omits it.
    private static func loadFreeSpace(_ url: URL?) async -> Int64? {
        guard let url else { return nil }
        return await Task.detached { () -> Int64? in
            do {
                let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                return values.volumeAvailableCapacityForImportantUsage
            } catch {
                return nil
            }
        }.value
    }
}

#if DEBUG
#Preview {
    StatusBar(
        selected: [PreviewFixtures.fileItems[0]],
        folder: PreviewFixtures.folderURL
    )
    .frame(width: 900)
}
#endif
