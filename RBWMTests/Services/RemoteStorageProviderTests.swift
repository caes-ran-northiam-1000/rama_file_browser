import XCTest
@testable import RBWM

private struct MockSFTPCommandRunner: SFTPCommandRunning {
    let output: String
    func run(host: String, batch: String) async throws -> String {
        XCTAssertTrue(batch.contains("ls -la"))
        return output
    }
    func cancelAll() async {}
}

final class RemoteStorageProviderTests: XCTestCase {
    func testListsSortsAndPaginates() async throws {
        let output = """
        total 16
        drwxr-xr-x  2 user group 4096 Jan 14 12:34 Documents
        -rw-r--r--  1 user group 123 Jan 14 12:34 README file.md
        -rw-r--r--  1 user group 456 Jan 14 12:34 alpha.txt
        """
        let provider = try SFTPReadOnlyProvider(host: "test-host", runner: MockSFTPCommandRunner(output: output))
        let first = try await provider.list(path: "/home/user", pageSize: 2)
        XCTAssertEqual(first.entries.map(\.name), ["alpha.txt", "Documents"])
        XCTAssertEqual(first.nextPageToken, "2")
        let second = try await provider.list(path: "/home/user", pageToken: first.nextPageToken, pageSize: 2)
        XCTAssertEqual(second.entries.map(\.name), ["README file.md"])
        XCTAssertNil(second.nextPageToken)
        XCTAssertEqual(second.entries.first?.size, 123)
    }

    func testRejectsUnsafeHostsAndPaths() {
        XCTAssertThrowsError(try SFTPReadOnlyProvider(host: "-oProxyCommand=evil"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider(host: "host;touch"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider(host: "user@@host"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider(host: "@host"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider.validateRemotePath("../outside"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider.validateRemotePath("-oProxyCommand=evil"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider.validateRemotePath("/safe/../../outside"))
        XCTAssertThrowsError(try SFTPReadOnlyProvider.validateRemotePath("/safe\nquit"))
    }

    func testRootListingUsesAbsolutePathsAndAcceptsACLPermissionMarkers() throws {
        let output = """
        -rw-r--r--@  1 user group 20 Jan 14 12:34 file.txt
        drwxr-xr-x+  2 user group 4096 Jan 14 12:34 folder
        """
        let entries = try SFTPReadOnlyProvider.parseLongListing(output, parentPath: "/")
        XCTAssertEqual(entries.map(\.path), ["/file.txt", "/folder"])
        XCTAssertEqual(entries.map(\.kind), [.file, .directory])
    }

    func testParsesDirectorySymlinkAndRegularFiles() throws {
        let output = """
        drwxr-xr-x  2 user group 4096 Jan 14 12:34 folder
        lrwxrwxrwx  1 user group 8 Jan 14 12:34 shortcut -> folder
        -rw-r--r--  1 user group 20 Jan 14 12:34 file.txt
        """
        let entries = try SFTPReadOnlyProvider.parseLongListing(output, parentPath: ".")
        XCTAssertEqual(entries.map(\.kind), [.file, .directory, .symbolicLink])
        XCTAssertEqual(entries.map(\.path), ["file.txt", "folder", "shortcut"])
    }
}
