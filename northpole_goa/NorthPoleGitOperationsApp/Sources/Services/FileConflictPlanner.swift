import Foundation

enum FileConflictResolution: String, CaseIterable, Codable, Hashable, Sendable {
    case keepBoth
    case skip
    case replace
    case mergeDirectories
}

struct FileConflict: Identifiable, Equatable, Sendable {
    let source: URL
    let destination: URL
    let sourceIsDirectory: Bool
    let destinationIsDirectory: Bool
    let sourceSize: Int64?
    let destinationSize: Int64?
    let sourceIdentity: FileIdentity?
    let destinationIdentity: FileIdentity?
    let sourceSnapshot: FileOperationSnapshot?
    let destinationSnapshot: FileOperationSnapshot?
    var id: String { destination.standardizedFileURL.path }
}

struct FileConflictDecision: Equatable, Sendable {
    let conflict: FileConflict
    let resolution: FileConflictResolution
    let resolvedDestination: URL?
    let requiresConfirmation: Bool
}

struct FileConflictPlan: Equatable, Sendable {
    let destinationFolder: URL
    let decisions: [FileConflictDecision]
    var skippedCount: Int { decisions.filter { $0.resolution == .skip }.count }
    var replacementCount: Int { decisions.filter { $0.resolution == .replace }.count }
    var mergeCount: Int { decisions.filter { $0.resolution == .mergeDirectories }.count }
}

/// Shared collision analysis for copy, move, rename and future synchronization surfaces.
/// Planning is side-effect free; callers must explicitly confirm destructive decisions.
enum FileConflictPlanner {
    static func plan(
        sources: [URL],
        into destinationFolder: URL,
        defaultResolution: FileConflictResolution = .keepBoth
    ) throws -> FileConflictPlan {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: destinationFolder.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw FileOperationError.invalidTransfer
        }

        try validateSources(sources, into: destinationFolder)

        let decisions = sources.compactMap { source -> FileConflictDecision? in
            let destination = destinationFolder.appendingPathComponent(source.lastPathComponent)
            guard existsWithoutFollowingLinks(destination) else { return nil }
            var sourceIsDirectory = ObjCBool(false)
            var destinationIsDirectory = ObjCBool(false)
            _ = FileManager.default.fileExists(atPath: source.path, isDirectory: &sourceIsDirectory)
            _ = FileManager.default.fileExists(atPath: destination.path, isDirectory: &destinationIsDirectory)
            let conflict = FileConflict(
                source: source,
                destination: destination,
                sourceIsDirectory: sourceIsDirectory.boolValue,
                destinationIsDirectory: destinationIsDirectory.boolValue,
                sourceSize: size(at: source),
                destinationSize: size(at: destination),
                sourceIdentity: FileOperations.identity(of: source),
                destinationIdentity: FileOperations.identity(of: destination),
                sourceSnapshot: FileOperations.operationSnapshot(of: source),
                destinationSnapshot: FileOperations.operationSnapshot(of: destination)
            )
            let allowedResolution = defaultResolution == .mergeDirectories
                && (!sourceIsDirectory.boolValue || !destinationIsDirectory.boolValue)
                ? .skip
                : defaultResolution
            let resolvedDestination: URL?
            switch allowedResolution {
            case .keepBoth:
                resolvedDestination = uniqueSibling(for: source, in: destinationFolder)
            case .skip:
                resolvedDestination = nil
            case .replace, .mergeDirectories:
                resolvedDestination = destination
            }
            return FileConflictDecision(
                conflict: conflict,
                resolution: allowedResolution,
                resolvedDestination: resolvedDestination,
                requiresConfirmation: allowedResolution == .replace || allowedResolution == .mergeDirectories
            )
        }
        return FileConflictPlan(destinationFolder: destinationFolder, decisions: decisions)
    }

    private static func validateSources(_ sources: [URL], into destinationFolder: URL) throws {
        for source in sources {
            guard FileManager.default.fileExists(atPath: source.path) else {
                throw FileOperationError.failed("A source item is no longer available.")
            }
            try FileOperations.validateTransfer(source, into: destinationFolder)
        }
    }

    /// Rechecks the identities captured during planning before any replace or merge runs.
    /// A file replaced, edited or removed after review invalidates the complete plan.
    static func isCurrent(_ plan: FileConflictPlan) -> Bool {
        plan.decisions.allSatisfy { decision in
            guard let sourceIdentity = decision.conflict.sourceIdentity,
                  let destinationIdentity = decision.conflict.destinationIdentity,
                  let sourceSnapshot = decision.conflict.sourceSnapshot,
                  let destinationSnapshot = decision.conflict.destinationSnapshot else { return false }
            return FileOperations.identity(of: decision.conflict.source) == sourceIdentity
                && FileOperations.identity(of: decision.conflict.destination) == destinationIdentity
                && FileOperations.operationSnapshot(of: decision.conflict.source) == sourceSnapshot
                && FileOperations.operationSnapshot(of: decision.conflict.destination) == destinationSnapshot
        }
    }

    /// Only ordinary directories can be merged. Packages and symbolic links remain atomic items.
    static func isMergeableDirectory(_ url: URL) -> Bool {
        var metadata = stat()
        guard url.path.withCString({ lstat($0, &metadata) }) == 0,
              metadata.st_mode & S_IFMT == S_IFDIR else { return false }
        return (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true
    }

    static func uniqueSibling(for source: URL, in folder: URL) -> URL {
        let filename = source.lastPathComponent
        let ext = (filename as NSString).pathExtension
        let base = (filename as NSString).deletingPathExtension
        var index = 1
        while true {
            let suffix = index == 1 ? " copy" : " copy \(index)"
            let candidateName = ext.isEmpty ? base + suffix : base + suffix + "." + ext
            let candidate = folder.appendingPathComponent(candidateName)
            if !existsWithoutFollowingLinks(candidate) { return candidate }
            index += 1
        }
    }

    private static func existsWithoutFollowingLinks(_ url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { lstat($0, &info) } == 0
    }

    private static func size(at url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attributes[.size] as? NSNumber else { return nil }
        return number.int64Value
    }
}
