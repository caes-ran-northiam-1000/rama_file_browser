import Foundation

/// Private staging helpers shared by copy, move and archive operations.
extension FileOperations {
    static func makeStagingDirectory(in parent: URL, prefix: String) throws -> URL {
        let directory = parent.appendingPathComponent("\(prefix)\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        return directory
    }

    static func createArchive(from url: URL, at staging: URL, keepParent: Bool) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc"]
            + (keepParent ? ["--keepParent"] : [])
            + [url.path, staging.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw FileOperationError.failed(error.localizedDescription)
        }
        let details = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: details, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw FileOperationError.failed(
                message.flatMap { $0.isEmpty ? nil : $0 } ?? "The archive could not be created."
            )
        }
    }


}
