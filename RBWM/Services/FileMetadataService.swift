import Foundation
import UniformTypeIdentifiers

struct FileMetadata: Equatable, Sendable {
    let url: URL
    let kind: String
    let typeIdentifier: String?
    let size: Int64?
    let allocatedSize: Int64?
    let createdAt: Date?
    let modifiedAt: Date?
    let accessedAt: Date?
    let owner: String?
    let group: String?
    let permissions: String?
    let inode: UInt64?
    let linkCount: Int?
    let volumeName: String?
    let isDirectory: Bool
    let isPackage: Bool
    let isSymbolicLink: Bool
    let isHidden: Bool
    let isReadable: Bool
    let isWritable: Bool
    let isExecutable: Bool
    let symbolicLinkDestination: String?
}

/// Reads filesystem metadata without opening or reading document contents.
/// Optional POSIX attributes degrade independently when a volume does not expose them.
struct FileMetadataService: Sendable {
    func metadata(for url: URL) async throws -> FileMetadata {
        let worker = Task.detached(priority: .utility) {
            try Self.readMetadata(for: url)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func readMetadata(for url: URL) throws -> FileMetadata {
        try Task.checkCancellation()
        let resourceKeys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey,
            .isReadableKey, .isWritableKey, .isExecutableKey, .contentTypeKey,
            .localizedTypeDescriptionKey, .fileSizeKey, .fileAllocatedSizeKey,
            .volumeNameKey, .contentAccessDateKey, .creationDateKey, .contentModificationDateKey
        ]
        let values = try url.resourceValues(forKeys: resourceKeys)
        let attributes = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? values.fileSize.map(Int64.init)
        let allocated = values.fileAllocatedSize.map(Int64.init)
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        let linkCount = (attributes[.referenceCount] as? NSNumber)?.intValue
        let destination = values.isSymbolicLink == true
            ? try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
            : nil

        return FileMetadata(
            url: url,
            kind: values.localizedTypeDescription ?? "Unknown",
            typeIdentifier: values.contentType?.identifier,
            size: size,
            allocatedSize: allocated,
            createdAt: attributes[.creationDate] as? Date ?? values.creationDate,
            modifiedAt: attributes[.modificationDate] as? Date ?? values.contentModificationDate,
            accessedAt: values.contentAccessDate,
            owner: attributes[.ownerAccountName] as? String,
            group: attributes[.groupOwnerAccountName] as? String,
            permissions: permissions.map { String(format: "%04o", $0) },
            inode: inode,
            linkCount: linkCount,
            volumeName: values.volumeName,
            isDirectory: values.isDirectory ?? false,
            isPackage: values.isPackage ?? false,
            isSymbolicLink: values.isSymbolicLink ?? false,
            isHidden: values.isHidden ?? false,
            isReadable: values.isReadable ?? false,
            isWritable: values.isWritable ?? false,
            isExecutable: values.isExecutable ?? false,
            symbolicLinkDestination: destination
        )
    }
}
