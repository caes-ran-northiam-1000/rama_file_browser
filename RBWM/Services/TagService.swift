import Darwin
import Foundation

/// Native Finder tags (brief §8.9). Writes Finder's property-list extended attribute
/// directly so the existing tag names, colors and unrelated tags can be preserved.
struct TagService: Sendable {
    private static let tagsAttribute = "com.apple.metadata:_kMDItemUserTags"

    /// The Finder name for each planet tag.
    static func finderName(for color: TagColor) -> String {
        color.rawValue.capitalizedFirst
    }

    /// Adds a color tag and keeps any other tags the file already has.
    func add(_ color: TagColor, to url: URL) throws {
        let currentTags = try readTags(on: url)
        let colorName = Self.finderName(for: color)
        let retainedTags = currentTags.filter { Self.displayName(of: $0) != colorName }
        try setTags(retainedTags + [Self.finderValue(for: color)], on: url)
    }

    /// Removes a color tag and keeps the rest.
    func remove(_ color: TagColor, from url: URL) throws {
        let colorName = Self.finderName(for: color)
        let currentTags = try readTags(on: url)
        let retainedTags = currentTags.filter { Self.displayName(of: $0) != colorName }
        try setTags(retainedTags, on: url)
    }

    /// Finder's palette indexes differ from the visible color-menu order.
    private static func finderValue(for color: TagColor) -> String {
        let paletteIndex: Int
        switch color {
        case .mercury: paletteIndex = 1
        case .venus: paletteIndex = 2
        case .earth: paletteIndex = 3
        case .mars: paletteIndex = 4
        case .jupiter: paletteIndex = 5
        case .saturn: paletteIndex = 6
        case .uranus: paletteIndex = 7
        case .neptune: paletteIndex = 0
        case .pluto: paletteIndex = 0
        }
        return "\(finderName(for: color))\n\(paletteIndex)"
    }

    private static func displayName(of finderValue: String) -> String {
        finderValue.components(separatedBy: "\n").first ?? finderValue
    }

    private func readTags(on url: URL) throws -> [String] {
        let attributeSize = url.path.withCString { path in
            Self.tagsAttribute.withCString { attribute in
                getxattr(path, attribute, nil, 0, 0, 0)
            }
        }

        guard attributeSize >= 0 else {
            let errorCode = errno
            if errorCode == ENOATTR {
                return []
            }
            throw Self.posixError(errorCode, for: url)
        }

        guard attributeSize > 0 else {
            return []
        }

        var data = Data(count: attributeSize)
        let bytesRead = data.withUnsafeMutableBytes { storage in
            url.path.withCString { path in
                Self.tagsAttribute.withCString { attribute in
                    getxattr(path, attribute, storage.baseAddress, storage.count, 0, 0)
                }
            }
        }

        guard bytesRead == attributeSize else {
            let errorCode = bytesRead < 0 ? errno : EIO
            throw Self.posixError(errorCode, for: url)
        }

        let propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let tags = propertyList as? [String] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        return tags
    }

    private func setTags(_ tags: [String], on url: URL) throws {
        guard !tags.isEmpty else {
            let result = url.path.withCString { path in
                Self.tagsAttribute.withCString { attribute in
                    removexattr(path, attribute, 0)
                }
            }
            guard result == 0 else {
                let errorCode = errno
                if errorCode == ENOATTR {
                    return
                }
                throw Self.posixError(errorCode, for: url)
            }
            return
        }

        let data = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
        let result = data.withUnsafeBytes { storage in
            url.path.withCString { path in
                Self.tagsAttribute.withCString { attribute in
                    setxattr(path, attribute, storage.baseAddress, storage.count, 0, 0)
                }
            }
        }

        guard result == 0 else {
            throw Self.posixError(errno, for: url)
        }
    }

    private static func posixError(_ code: Int32, for url: URL) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSFilePathErrorKey: url.path]
        )
    }
}
