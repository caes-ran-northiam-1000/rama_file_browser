import SwiftUI

/// Compact, count-aware preview shared by all native in-app file drag sources.
struct FileDragPreview: View {
    let urls: [URL]

    private var title: String {
        guard urls.count > 1 else { return urls.first?.lastPathComponent ?? "Item" }
        return "\(urls.count.formatted()) items"
    }

    private var subtitle: String {
        guard urls.count > 1 else { return "Drag to move or copy" }
        return "Selected files and folders"
    }

    private var symbol: String {
        guard urls.count == 1, let url = urls.first else { return "doc.on.doc.fill" }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue ? "folder.fill" : "doc.fill"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.themeAccent)
                .frame(width: 38, height: 38)
                .background(Color.themeAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            if urls.count > 1 {
                Text(urls.count.formatted())
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        .frame(maxWidth: 270)
    }
}
