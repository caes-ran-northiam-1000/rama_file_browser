import XCTest
@testable import RBWM

final class GitHubCredentialHelperTests: XCTestCase {
    func testCredentialHelperReturnsConnectedAccountOnlyForGitHubHTTPS() {
        let credential = GitHubCredential(
            login: "x-access-token",
            token: "test-token",
            accountLogin: "caes-ran-northiam-1000"
        )
        let githubInput = Data("protocol=https\nhost=github.com\n\n".utf8)
        let otherHostInput = Data("protocol=https\nhost=github.com.evil.example\n\n".utf8)

        XCTAssertEqual(
            GitHubGitAskPass.credentialHelperAnswer(
                action: "get",
                input: githubInput,
                credential: credential
            ),
            "username=caes-ran-northiam-1000\npassword=test-token\n\n"
        )
        XCTAssertNil(
            GitHubGitAskPass.credentialHelperAnswer(
                action: "get",
                input: otherHostInput,
                credential: credential
            )
        )
        XCTAssertNil(
            GitHubGitAskPass.credentialHelperAnswer(
                action: "store",
                input: githubInput,
                credential: credential
            )
        )
    }

    func testCredentialHelperOverridesOnlyGitHubConfiguredHelpers() throws {
        let helperArguments = GitHubGitAskPass.credentialHelperArguments(
            executablePath: "/Applications/Rama File Browser.app/Contents/MacOS/Rama File Browser"
        )
        let configuredHelper = try gitOutput(
            ["-c", "credential.helper=store"] + helperArguments
                + ["config", "--get-urlmatch", "credential.helper", "https://github.com/owner/repo.git"]
        )
        let unrelatedHostHelper = try gitOutput(
            ["-c", "credential.helper=store"] + helperArguments
                + ["config", "--get-urlmatch", "credential.helper", "https://gitlab.com/owner/repo.git"]
        )

        XCTAssertTrue(configuredHelper.contains("--rbwm-github-credential-helper"))
        XCTAssertTrue(configuredHelper.contains("Rama File Browser.app"))
        XCTAssertEqual(unrelatedHostHelper, "store")
    }

    private func gitOutput(_ arguments: [String]) throws -> String {
        guard let gitURL = GitService.locateGit() else { throw GitServiceError.gitNotFound }
        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "GitHubCredentialHelperTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "Git credential helper configuration did not resolve."]
            )
        }
        return output.trimmingCharacters(in: .newlines)
    }
}
