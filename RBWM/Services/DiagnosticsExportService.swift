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
        var warnings: [String] = []
        var activityCounts: [String: Int] = [:]
        var activityCount = 0
        var workspaceCount = 0
        var searchCount = 0

        do {
            try await activityLog.load()
            let entries = await activityLog.entries
            activityCount = entries.count
            for entry in entries {
                activityCounts[entry.kind.rawValue, default: 0] += 1
            }
        } catch {
            warnings.append("Activity summary unavailable")
        }

        do {
            try await workspaceStore.load()
            workspaceCount = await workspaceStore.workspaces.count
        } catch {
            warnings.append("Workspace summary unavailable")
        }

        do {
            try await searchHistoryStore.load()
            searchCount = await searchHistoryStore.entries.count
        } catch {
            warnings.append("Search history summary unavailable")
        }

        let info = Bundle.main.infoDictionary ?? [:]
        #if arch(arm64)
        let architecture = "arm64"
        #elseif arch(x86_64)
        let architecture = "x86_64"
        #else
        let architecture = "unknown"
        #endif
        return DiagnosticsSnapshot(
            generatedAt: Date(),
            appVersion: info["CFBundleShortVersionString"] as? String ?? "Unknown",
            appBuild: info["CFBundleVersion"] as? String ?? "Unknown",
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: architecture,
            processorCount: ProcessInfo.processInfo.activeProcessorCount,
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
            featureFlags: [
                "comments": FeatureFlags.commentsEnabled,
                "git": FeatureFlags.gitEnabled,
                "search": FeatureFlags.searchEnabled,
                "terminal": FeatureFlags.terminalEnabled,
                "thumbnails": FeatureFlags.thumbnailsEnabled
            ],
            activityCount: activityCount,
            activityCountsByKind: activityCounts,
            savedWorkspaceCount: workspaceCount,
            recentSearchCount: searchCount,
            warnings: warnings
        )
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
