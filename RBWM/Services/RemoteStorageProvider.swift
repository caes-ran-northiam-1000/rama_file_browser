import Foundation

struct RemoteDirectoryEntry: Identifiable, Equatable, Sendable {
    let name: String
    let path: String
    let kind: RemoteEntryKind
    let size: UInt64?
    let permissions: String?
    var id: String { path }
}

enum RemoteEntryKind: String, Equatable, Sendable {
    case file
    case directory
    case symbolicLink
    case unknown
}

struct RemoteDirectoryPage: Equatable, Sendable {
    let entries: [RemoteDirectoryEntry]
    let nextPageToken: String?
}

enum RemoteProviderError: LocalizedError, Equatable {
    case invalidHost
    case invalidPath
    case authenticationFailed(String)
    case disconnected(String)
    case invalidListing(String)
    case unsupportedOperation

    var errorDescription: String? {
        switch self {
        case .invalidHost: "Enter a valid SSH host alias or user@host value."
        case .invalidPath: "The remote path contains an unsupported or unsafe value."
        case .authenticationFailed(let details): "SSH authentication failed: \(details)"
        case .disconnected(let details): "The SSH server could not be reached: \(details)"
        case .invalidListing(let details): "The SFTP server returned an unsupported directory listing: \(details)"
        case .unsupportedOperation: "This remote provider is read-only. File mutations are not supported."
        }
    }
}

protocol RemoteStorageProvider: Sendable {
    var providerIdentifier: String { get }
    func list(path: String, pageToken: String?, pageSize: Int) async throws -> RemoteDirectoryPage
    func metadata(path: String) async throws -> RemoteDirectoryEntry
    func cancelAll() async
}

struct SFTPReadOnlyProvider: RemoteStorageProvider {
    let host: String
    private let runner: any SFTPCommandRunning
    var providerIdentifier: String { "sftp" }

    init(host: String, runner: any SFTPCommandRunning = OpenSSHSFTPCommandRunner()) throws {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._@-")
        let atCount = value.filter { $0 == "@" }.count
        let hostParts = value.split(separator: "@", omittingEmptySubsequences: false).map(String.init)
        let username = hostParts.count == 2 ? hostParts[0] : nil
        let hostPart = hostParts.last ?? ""
        guard !value.isEmpty, !value.hasPrefix("-"), atCount <= 1,
              username.map({ !$0.isEmpty && !$0.hasPrefix("-") }) ?? true,
              !hostPart.isEmpty, !hostPart.hasPrefix("-"),
              value.unicodeScalars.allSatisfy(allowed.contains) else {
            throw RemoteProviderError.invalidHost
        }
        self.host = value
        self.runner = runner
    }

    func list(path: String = ".", pageToken: String? = nil, pageSize: Int = 200) async throws -> RemoteDirectoryPage {
        let remotePath = try Self.validateRemotePath(path)
        let output = try await runner.run(host: host, batch: "ls -la \(Self.quote(remotePath))\n")
        let entries = try Self.parseLongListing(output, parentPath: remotePath)
        let start = max(0, Int(pageToken ?? "0") ?? 0)
        let limit = min(max(1, pageSize), 500)
        guard start < entries.count else { return RemoteDirectoryPage(entries: [], nextPageToken: nil) }
        let page = Array(entries.dropFirst(start).prefix(limit))
        let next = start + page.count
        return RemoteDirectoryPage(entries: page, nextPageToken: next < entries.count ? String(next) : nil)
    }

    func metadata(path: String) async throws -> RemoteDirectoryEntry {
        let validated = try Self.validateRemotePath(path)
        let parent = (validated as NSString).deletingLastPathComponent
        let name = (validated as NSString).lastPathComponent
        var token: String?
        repeat {
            let page = try await list(path: parent.isEmpty ? "." : parent, pageToken: token, pageSize: 500)
            if let item = page.entries.first(where: { $0.name == name }) { return item }
            token = page.nextPageToken
        } while token != nil
        throw RemoteProviderError.invalidListing("the requested path was not present in the listing")
    }

    func cancelAll() async { await runner.cancelAll() }

    static func validateRemotePath(_ path: String) throws -> String {
        guard !path.isEmpty, !path.hasPrefix("-"),
              !path.contains("\0"), !path.contains("\n"), !path.contains("\r"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." }) else {
            throw RemoteProviderError.invalidPath
        }
        return path
    }

    static func parseLongListing(_ output: String, parentPath: String) throws -> [RemoteDirectoryEntry] {
        let expression = try NSRegularExpression(
            pattern: #"^([bcdlps-][rwxStTs-]{9}[+@.]?)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\S+\s+\S+\s+(.+)$"#
        )
        var entries: [RemoteDirectoryEntry] = []
        for line in output.components(separatedBy: .newlines) where !line.isEmpty && !line.hasPrefix("total ") {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = expression.firstMatch(in: line, range: range),
                  let permissionRange = Range(match.range(at: 1), in: line),
                  let sizeRange = Range(match.range(at: 2), in: line),
                  let nameRange = Range(match.range(at: 3), in: line),
                  let size = UInt64(line[sizeRange]) else {
                throw RemoteProviderError.invalidListing(line)
            }
            let permissions = String(line[permissionRange])
            let listedName = String(line[nameRange])
            let name = permissions.first == "l" ? String(listedName.components(separatedBy: " -> ").first ?? listedName) : listedName
            guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
                throw RemoteProviderError.invalidListing(name)
            }
            let kind: RemoteEntryKind
            switch permissions.first {
            case "d": kind = .directory
            case "l": kind = .symbolicLink
            case "-": kind = .file
            default: kind = .unknown
            }
            let parent = parentPath == "." ? "" : (parentPath == "/" ? "/" : (parentPath.hasSuffix("/") ? String(parentPath.dropLast()) : parentPath))
            let fullPath = parent.isEmpty ? name : (parent == "/" ? "/" + name : parent + "/" + name)
            entries.append(RemoteDirectoryEntry(name: name, path: fullPath, kind: kind, size: size, permissions: permissions))
        }
        return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func quote(_ path: String) -> String {
        "\"" + path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

protocol SFTPCommandRunning: Sendable {
    func run(host: String, batch: String) async throws -> String
    func cancelAll() async
}

struct OpenSSHSFTPCommandRunner: SFTPCommandRunning {
    private let registry: SFTPProcessRegistry
    init(registry: SFTPProcessRegistry = .shared) { self.registry = registry }

    func run(host: String, batch: String) async throws -> String {
        let id = UUID()
        let controller = SFTPProcessController()
        await registry.register(controller, id: id)
        defer { Task { await registry.remove(id: id) } }
        let worker = Task.detached(priority: .utility) { try controller.run(host: host, batch: batch) }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            controller.cancel()
            worker.cancel()
        }
    }

    func cancelAll() async { await registry.cancelAll() }
}

actor SFTPProcessRegistry {
    static let shared = SFTPProcessRegistry()
    private var controllers: [UUID: SFTPProcessController] = [:]
    fileprivate func register(_ controller: SFTPProcessController, id: UUID) { controllers[id] = controller }
    func remove(id: UUID) { _ = controllers.removeValue(forKey: id) }
    func cancelAll() {
        for process in controllers.values { process.cancel() }
        controllers.removeAll()
    }
}

private final class SFTPProcessController: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func run(host: String, batch: String) throws -> String {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")
        process.arguments = ["-q", "-b", "-", host]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        lock.lock()
        guard !cancelled else { lock.unlock(); throw CancellationError() }
        self.process = process
        do { try process.run(); lock.unlock() } catch {
            self.process = nil
            lock.unlock()
            throw error
        }
        input.fileHandleForWriting.write(Data((batch + "quit\n").utf8))
        try? input.fileHandleForWriting.close()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        lock.lock()
        self.process = nil
        let wasCancelled = cancelled
        lock.unlock()
        if wasCancelled { throw CancellationError() }
        let text = String(data: bytes, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            let details = String(data: Data(bytes.suffix(4_096)), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "sftp exited with an error"
            if details.localizedCaseInsensitiveContains("permission denied")
                || details.localizedCaseInsensitiveContains("authentication") {
                throw RemoteProviderError.authenticationFailed(details)
            }
            throw RemoteProviderError.disconnected(details)
        }
        return text
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = process
        lock.unlock()
        if active?.isRunning == true { active?.terminate() }
    }
}
