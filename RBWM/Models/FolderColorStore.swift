import Foundation
import Observation
import SwiftUI

enum FolderColor: String, CaseIterable, Codable, Identifiable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case purple
    case gray

    var id: String { rawValue }

    var title: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .gray: "Gray"
        }
    }

    var swatch: Color {
        switch self {
        case .red: Color(red: 0.91, green: 0.28, blue: 0.29)
        case .orange: Color(red: 0.96, green: 0.56, blue: 0.20)
        case .yellow: Color(red: 0.91, green: 0.75, blue: 0.22)
        case .green: Color(red: 0.28, green: 0.69, blue: 0.43)
        case .blue: Color(red: 0.29, green: 0.57, blue: 0.91)
        case .purple: Color(red: 0.61, green: 0.43, blue: 0.83)
        case .gray: Color(red: 0.52, green: 0.55, blue: 0.59)
        }
    }
}

struct FolderColorPathMove: Sendable {
    let source: URL
    let destination: URL

    var reversed: FolderColorPathMove {
        FolderColorPathMove(source: destination, destination: source)
    }
}

/// App-local folder labels. These never modify Finder metadata or the user's files.
@MainActor @Observable
final class FolderColorStore {
    static let shared = FolderColorStore()

    private let defaults: UserDefaults
    private let defaultsKey: String
    private(set) var colors: [String: FolderColor]

    init(
        defaults: UserDefaults = .standard,
        defaultsKey: String = "rbwm.folderColors.v1"
    ) {
        self.defaults = defaults
        self.defaultsKey = defaultsKey
        if let data = defaults.data(forKey: defaultsKey),
           let stored = try? JSONDecoder().decode([String: FolderColor].self, from: data) {
            colors = stored
        } else {
            colors = [:]
        }
    }

    func color(for url: URL) -> FolderColor? {
        colors[url.standardizedFileURL.path]
    }

    func set(_ color: FolderColor?, for url: URL) {
        let path = url.standardizedFileURL.path
        if let color {
            colors[path] = color
        } else {
            colors.removeValue(forKey: path)
        }
        persist()
        NotificationCenter.default.post(name: .rbwmFolderColorsChanged, object: url)
    }

    /// Rewrites every color label inside a moved or renamed folder subtree.
    func remapSubtrees(_ moves: [FolderColorPathMove]) {
        guard !moves.isEmpty else { return }
        var relocated: [String: FolderColor] = [:]
        var removedPaths = Set<String>()

        for move in moves {
            let source = move.source.standardizedFileURL.path
            let destination = move.destination.standardizedFileURL.path
            let prefix = source.hasSuffix("/") ? source : source + "/"
            for (path, color) in colors where path == source || path.hasPrefix(prefix) {
                let suffix = path == source ? "" : String(path.dropFirst(source.count))
                relocated[destination + suffix] = color
                removedPaths.insert(path)
            }
        }

        guard !removedPaths.isEmpty else { return }
        removedPaths.forEach { colors.removeValue(forKey: $0) }
        relocated.forEach { colors[$0.key] = $0.value }
        persist()
        NotificationCenter.default.post(name: .rbwmFolderColorsChanged, object: nil)
    }

    /// Produces an inverse that keeps folder labels aligned when the user undoes or redoes a move.
    func remapUndoCommand(moves: [FolderColorPathMove]) -> UndoableOperation {
        let inverseMoves = moves.map(\\.reversed)
        return UndoableOperation(label: "Folder Color") {
            await self.remapSubtrees(inverseMoves)
            return await self.remapUndoCommand(moves: inverseMoves)
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(colors) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}

extension Notification.Name {
    static let rbwmFolderColorsChanged = Notification.Name("rbwm.folderColors.changed")
}
