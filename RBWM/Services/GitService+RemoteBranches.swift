import Foundation

extension GitService {
    func createRemoteBranch(
        _ name: String,
        from startPoint: String,
        on remote: String,
        in root: URL,
        overridePath: String? = nil
    ) async throws {
        try await validateBranchName(name, in: root, overridePath: overridePath)
        guard !startPoint.isEmpty, !startPoint.hasPrefix("-"), !startPoint.contains(where: \.isNewline) else {
            throw GitServiceError.invalidStartPoint
        }
        let revision = try await runGitOutput(
            ["rev-parse", "--verify", "--end-of-options", "\(startPoint)^{commit}"],
            in: root,
            overridePath: overridePath
        )
        let commit = revision.trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteRef = "refs/heads/\(name)"
        let currentRefs = try await remoteHeadObjectIDs(
            remote,
            refs: [remoteRef],
            in: root,
            overridePath: overridePath
        )
        guard currentRefs[remoteRef] == nil else {
            throw GitServiceError.remoteBranchAlreadyExists(name)
        }
        try await runGit(
            ["push", "--force-with-lease=\(remoteRef):", remote, "\(commit):\(remoteRef)"],
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
        do {
            try await runGit(
                ["update-ref", "refs/remotes/\(remote)/\(name)", commit],
                in: root,
                overridePath: overridePath
            )
        } catch {
            throw GitServiceError.remoteBranchTrackingUpdateFailed(
                name: name,
                reason: error.localizedDescription
            )
        }
    }

    func renameRemoteBranch(
        _ name: String,
        to newName: String,
        on remote: String,
        in root: URL,
        overridePath: String? = nil
    ) async throws {
        try await validateBranchName(name, in: root, overridePath: overridePath)
        try await validateBranchName(newName, in: root, overridePath: overridePath)
        guard name != newName else { throw GitServiceError.remoteBranchNameUnchanged(name) }
        let plan = try await makeRemoteBranchRenamePlan(
            name,
            to: newName,
            on: remote,
            in: root,
            overridePath: overridePath
        )
        try await pushRemoteBranchRename(plan, on: remote, in: root, overridePath: overridePath)
        do {
            try await updateLocalRefsAfterRename(plan, on: remote, in: root, overridePath: overridePath)
        } catch {
            throw GitServiceError.remoteBranchRenameLocalUpdateFailed(
                oldName: name,
                newName: newName,
                reason: error.localizedDescription
            )
        }
    }

    func deleteRemoteBranch(
        _ name: String,
        from remote: String,
        in root: URL,
        overridePath: String? = nil
    ) async throws {
        try await validateBranchName(name, in: root, overridePath: overridePath)
        let remoteRef = "refs/heads/\(name)"
        let remoteRefs = try await remoteHeadObjectIDs(
            remote,
            refs: [remoteRef],
            in: root,
            overridePath: overridePath
        )
        guard let commit = remoteRefs[remoteRef] else {
            throw GitServiceError.remoteBranchNotFound(name)
        }
        try await runGit(
            ["push", "--force-with-lease=\(remoteRef):\(commit)", remote, ":\(remoteRef)"],
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
        do {
            try await runGit(
                ["update-ref", "-d", "refs/remotes/\(remote)/\(name)"],
                in: root,
                overridePath: overridePath
            )
        } catch {
            throw GitServiceError.remoteBranchDeleteLocalCleanupFailed(
                name: name,
                reason: error.localizedDescription
            )
        }
    }

    private func makeRemoteBranchRenamePlan(
        _ name: String,
        to newName: String,
        on remote: String,
        in root: URL,
        overridePath: String?
    ) async throws -> RemoteBranchRenamePlan {
        let sourceRef = "refs/heads/\(name)"
        let destinationRef = "refs/heads/\(newName)"
        let trackingRef = "refs/remotes/\(remote)/\(name)"
        let destinationTrackingRef = "refs/remotes/\(remote)/\(newName)"
        let refs = try await remoteHeadObjectIDs(
            remote,
            refs: [sourceRef, destinationRef],
            in: root,
            overridePath: overridePath
        )
        guard refs[sourceRef] != nil else { throw GitServiceError.remoteBranchNotFound(name) }
        guard refs[destinationRef] == nil else {
            throw GitServiceError.remoteBranchAlreadyExists(newName)
        }
        let localTrackingBranches = try await branches(in: root, overridePath: overridePath)
            .filter { !$0.isRemote && $0.upstream == "\(remote)/\(name)" }
            .map(\.name)
        try await runGit(
            ["fetch", remote, "+\(sourceRef):\(trackingRef)"],
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
        let revision = try await runGitOutput(
            ["rev-parse", "--verify", "\(trackingRef)^{commit}"],
            in: root,
            overridePath: overridePath
        )
        return RemoteBranchRenamePlan(
            sourceRef: sourceRef,
            destinationRef: destinationRef,
            trackingRef: trackingRef,
            destinationTrackingRef: destinationTrackingRef,
            commit: revision.trimmingCharacters(in: .whitespacesAndNewlines),
            localTrackingBranches: localTrackingBranches,
            newName: newName
        )
    }

    private func pushRemoteBranchRename(
        _ plan: RemoteBranchRenamePlan,
        on remote: String,
        in root: URL,
        overridePath: String?
    ) async throws {
        try await runGit(
            [
                "push",
                "--atomic",
                "--force-with-lease=\(plan.sourceRef):\(plan.commit)",
                "--force-with-lease=\(plan.destinationRef):",
                remote,
                "\(plan.trackingRef):\(plan.destinationRef)",
                ":\(plan.sourceRef)"
            ],
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
    }

    private func updateLocalRefsAfterRename(
        _ plan: RemoteBranchRenamePlan,
        on remote: String,
        in root: URL,
        overridePath: String?
    ) async throws {
        try await runGit(
            ["update-ref", plan.destinationTrackingRef, plan.commit],
            in: root,
            overridePath: overridePath
        )
        for localBranch in plan.localTrackingBranches {
            try await setUpstream(
                for: localBranch,
                to: "\(remote)/\(plan.newName)",
                in: root,
                overridePath: overridePath
            )
        }
        try await runGit(
            ["update-ref", "-d", plan.trackingRef, plan.commit],
            in: root,
            overridePath: overridePath
        )
    }

    private func remoteHeadObjectIDs(
        _ remote: String,
        refs: [String],
        in root: URL,
        overridePath: String?
    ) async throws -> [String: String] {
        let output = try await runGitOutput(
            ["ls-remote", "--heads", remote] + refs,
            in: root,
            overridePath: overridePath,
            authenticateWithGitHub: true
        )
        var objectIDs: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let separator = line.firstIndex(of: "\t") else { continue }
            objectIDs[String(line[separator...].dropFirst())] = String(line[..<separator])
        }
        return objectIDs
    }
}

private struct RemoteBranchRenamePlan {
    let sourceRef: String
    let destinationRef: String
    let trackingRef: String
    let destinationTrackingRef: String
    let commit: String
    let localTrackingBranches: [String]
    let newName: String
}
