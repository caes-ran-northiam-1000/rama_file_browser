import AppKit
import SwiftUI

/// Reusable card-grid presentation for the standalone and embedded Search surfaces.
@MainActor
@MainActor
struct SearchResultsGrid<MenuContent: View>: View {
    let results: [FileItem]
    @Binding var selection: Set<FileItem.ID>
    let pinnedPaths: Set<String>
    let onOpen: (FileItem) -> Void
    let menuContent: ([FileItem]) -> MenuContent

    private var selectedItems: [FileItem] {
        results.filter { selection.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 188), spacing: 12)], spacing: 12) {
                ForEach(results) { item in
                    SearchResultCard(
                        item: item,
                        isSelected: selection.contains(item.id),
                        isPinned: pinnedPaths.contains(item.url.standardizedFileURL.path),
                        onSelect: { select(item) },
                        onOpen: { onOpen(item) },
                        menuContent: { menuContent(contextItems(for: item)) }
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func contextItems(for item: FileItem) -> [FileItem] {
        guard selection.contains(item.id), !selectedItems.isEmpty else { return [item] }
        return selectedItems
    }

    private func select(_ item: FileItem) {
        if NSEvent.modifierFlags.contains(.command) {
            if selection.contains(item.id) {
                selection.remove(item.id)
            } else {
                selection.insert(item.id)
            }
        } else {
            selection = [item.id]
        }
    }
}

@MainActor
@MainActor
private struct SearchResultCard<MenuContent: View>: View {
    let item: FileItem
    let isSelected: Bool
    let isPinned: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let menuContent: () -> MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(item.isDirectory ? Color.themeAccent.opacity(0.12) : Color.primary.opacity(0.055))
                    SystemFileIcon(item: item, size: 28)
                }
                .frame(width: 46, height: 46)
                Spacer()
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.themeAccent)
                        .padding(6)
                        .background(Color.themeAccent.opacity(0.1), in: Circle())
                }
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.themeAccent)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(locationText)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                HStack(spacing: 6) {
                    Text(item.isDirectory ? "Folder" : item.kind)
                    Spacer(minLength: 0)
                    Text(item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                    if !item.isDirectory, let size = item.size {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                }
                .font(.system(size: 9))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.cardSelected : Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.themeAccent.opacity(0.65) : Color.primary.opacity(0.07),
                    lineWidth: isSelected ? 1.3 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { onSelect() }
        .onTapGesture(count: 2) { onOpen() }
        .contextMenu { menuContent() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name), \(item.isDirectory ? "folder" : item.kind), \(locationText)")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityIdentifier("search.result.\(item.id)")
        .help("Click to select · Double-click to open")
        .draggable(item.url)
    }

    private var locationText: String {
        (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}
