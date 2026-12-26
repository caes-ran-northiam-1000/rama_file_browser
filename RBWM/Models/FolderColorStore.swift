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

/// App-local folder labels. These never modify Finder metadata or the user's files.
@MainActor @Observable
final class FolderColorStore {
    static let shared = FolderColorStore()
    private static let defaultsKey = "rbwm.folderColors.v1"

    private(set) var colors: [String: FolderColor]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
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
        guard let data = try? JSONEncoder().encode(colors) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        NotificationCenter.default.post(name: .rbwmFolderColorsChanged, object: url)
    }
}

extension Notification.Name {
    static let rbwmFolderColorsChanged = Notification.Name("rbwm.folderColors.changed")
}
