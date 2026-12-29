import Foundation

/// Privacy-safe metadata exported for support. No paths, filenames, query strings or event text.
struct DiagnosticsSnapshot: Codable, Equatable, Sendable {
    let generatedAt: Date
    let appVersion: String
    let appBuild: String
    let operatingSystem: String
    let architecture: String
    let processorCount: Int
    let physicalMemoryBytes: UInt64
    let featureFlags: [String: Bool]
    let activityCount: Int
    let activityCountsByKind: [String: Int]
    let savedWorkspaceCount: Int
    let recentSearchCount: Int
    let warnings: [String]
}

/// Builds and exports a support report containing only app/system metadata and aggregate counts.
struct DiagnosticsExportService: Sendable {
    let activityLog: ActivityLog
    let workspaceStore: WorkspaceStore
    let searchHistoryStore: SearchHistoryStore

    init(
        activityLog: ActivityLog = .shared,
        workspaceStore: WorkspaceStore = .shared,
        searchHistoryStore: SearchHistoryStore = .shared
    ) {
        self.activityLog = activityLog
        self.workspaceStore = workspaceStore
        self.searchHistoryStore = searchHistoryStore
    }

    func snapshot() async -> DiagnosticsSnapshot {
        let activity = await activitySummary()
        let workspaces = await workspaceSummary()
        let searches = await searchSummary()
        let info = Bundle.main.infoDictionary ?? [:]
        return DiagnosticsSnapshot(
            generatedAt: Date(),
            appVersion: info["CFBundleShortVersionString"] as? String ?? "Unknown",
            appBuild: info["CFBundleVersion"] as? String ?? "Unknown",
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: Self.architecture,
            processorCount: ProcessInfo.processInfo.activeProcessorCount,
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
            featureFlags: Self.featureFlags,
            activityCount: activity.count,
            activityCountsByKind: activity.countsByKind,
            savedWorkspaceCount: workspaces.count,
            recentSearchCount: searches.count,
            warnings: [activity.warning, workspaces.warning, searches.warning].compactMap { $0 }
        )
    }

    private func activitySummary() async -> DiagnosticsActivitySummary {
        do {
            try await activityLog.load()
            let entries = await activityLog.entries
            var counts: [String: Int] = [:]
            for entry in entries {
                counts[entry.kind.rawValue, default: 0] += 1
            }
            return DiagnosticsActivitySummary(count: entries.count, countsByKind: counts, warning: nil)
        } catch {
            return DiagnosticsActivitySummary(
                count: 0,
                countsByKind: [:],
                warning: "Activity summary unavailable"
            )
        }
    }

    private func workspaceSummary() async -> DiagnosticsCountSummary {
        do {
            try await workspaceStore.load()
            return DiagnosticsCountSummary(count: await workspaceStore.workspaces.count, warning: nil)
        } catch {
            return DiagnosticsCountSummary(count: 0, warning: "Workspace summary unavailable")
        }
    }

    private func searchSummary() async -> DiagnosticsCountSummary {
        do {
            try await searchHistoryStore.load()
            return DiagnosticsCountSummary(count: await searchHistoryStore.entries.count, warning: nil)
        } catch {
            return DiagnosticsCountSummary(count: 0, warning: "Search history summary unavailable")
        }
    }

    private static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }

    private static var featureFlags: [String: Bool] {
        [
            "comments": FeatureFlags.commentsEnabled,
            "git": FeatureFlags.gitEnabled,
            "search": FeatureFlags.searchEnabled,
            "terminal": FeatureFlags.terminalEnabled,
            "thumbnails": FeatureFlags.thumbnailsEnabled
        ]
    }

    func export(to destination: URL) async throws -> DiagnosticsSnapshot {
        let report = await snapshot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(report)
        try data.write(to: destination, options: .atomic)
        return report
    }

    static func suggestedFileName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "RamaFileBrowser-Diagnostics-\(formatter.string(from: now)).json"
    }
}

private struct DiagnosticsCountSummary: Sendable {
    let count: Int
    let warning: String?
}

private struct DiagnosticsActivitySummary: Sendable {
    let count: Int
    let countsByKind: [String: Int]
    let warning: String?
}
