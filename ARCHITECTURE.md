# Architecture

## Runtime shape

RBWM is a native macOS SwiftUI application. XcodeGen's project.yml is authoritative; source folders are compiled directly, with no web frontend or runtime server. UI state is owned by observable Swift models on the main actor. Filesystem, search, metadata, duplicate hashing and persistence work run in services away from the UI.

## Main boundaries

| Area | Responsibility |
|---|---|
| RBWM/Models | Plain data models, Codable session snapshots, filters, locations, activity and Smart Folder definitions. |
| RBWM/Services/FileSystemService | Folder enumeration, FileItem construction and filesystem error mapping. |
| RBWM/Services/FileOperations | Safe create, rename, transfer, Bin, compression, duplicate and undo primitives. |
| RBWM/Services/DuplicateDetectionService | Read-only candidate grouping by size and streaming SHA-256 digest. |
| RBWM/Services/FileMetadataService | Read-only extended metadata retrieval for the inspector. |
| RBWM/Services/PersistenceStore | Atomic versioned JSON envelopes, legacy JSON decoding, backup and recovery notice. |
| RBWM/Services/CommentsStore | Folder-local comments, actor serialization and advisory cross-process locking. |
| RBWM/Services/FileOperationCenter | Sequential multi-item operation lifecycle, progress and cancellation between filesystem primitives. |
| RBWM/Services/SearchService and SavedSearchStore | Local search execution and persisted Smart Folder definitions. |
| RBWM/Views/Shell | Window composition, pane lifecycle, tab orchestration and action routing. |
| RBWM/Views/Content | Grid/List/Columns presentations over a tab's current snapshot. |
| RBWM/Views/Panels | Comments, metadata, duplicate results, batch rename and activity history. |

## Window and pane state

A WindowModel represents a single SwiftUI scene. It owns the tab collection, selected primary tab ID, optional secondary tab ID, active pane, closed-tab history and view preferences. Both panes use ordinary TabModel instances; the second pane is not a second window or a duplicate filesystem engine.

The tab strip remains window-wide. Selecting a tab assigns it to the currently focused pane unless the selected ID is already assigned to the other pane, in which case focus moves to that pane. Closing the secondary pane returns to single-pane presentation without deleting its tab. Session schema v3 persists pane assignment and focus; v1/v2 sessions decode as single-pane sessions.

Each pane has independent location, history, selection, view mode, sorting and filters. The main window lifecycle loads both visible tabs and maintains separate debounced directory watchers. The inspector and toolbar commands operate on the focused pane.

## Persistence and change propagation

Application Support stores share one PersistenceStore actor and window-independent actor stores. JSON files are written atomically inside an envelope with schemaVersion and payload. Existing unwrapped JSON is treated as legacy schema 0; the current ISO-8601 date strategy is preserved. Corrupt or unsupported data is backed up as .bak and safely reset with a notice.

Store actors post narrowly named notifications after mutations. Each window observes these notifications and reloads only the visible presentation that depends on the changed store. Comments are separate: their data stays in the containing folder and a deterministic folder key under Application Support obtains a POSIX advisory lock for cooperating processes.

## Filesystem safety

- New-file creation uses exclusive create rather than a check-then-create sequence.
- Transfer validation resolves source and destination symlinks before rejecting a directory transfer into its descendant.
- Batch rename checks the entire preview, verifies collisions, stages sources under unique temporary names, then finalizes destinations. If any stage fails, it attempts to restore original names.
- Undo restoration refuses to overwrite a new item occupying the original path.
- Duplicate detection never modifies content and hashes in bounded chunks rather than loading whole files into memory.
- The duplicate scan omits package descendants and symbolic links; hidden files follow the current preference.
- Metadata retrieval asks Foundation for resource values and file attributes but does not open document contents.

These safeguards reduce accidental data loss; filesystem races and non-cooperating third-party writers cannot be eliminated completely.

## Activity history and privacy

Activity is a local bounded JSON history of at most 500 events. Each event contains a category, timestamp, short action text, optional path and optional short detail. It deliberately does not store file contents or comment text. Users can filter it, export the visible filtered entries as CSV or clear the local history.

## Build, quality and release

- scripts/ci.sh regenerates the project, runs strict SwiftLint, builds with code coverage and executes unit/UI tests.
- .github/workflows/ci.yml runs on macOS 26 Apple Silicon and Intel, with a separate opt-in 10k/50k performance job.
- scripts/benchmark.sh creates local performance fixtures and records Xcode metrics/results.
- scripts/release.sh verifies the tag against MARKETING_VERSION, runs CI, archives an ad-hoc signed app and creates a ZIP/checksum.
- The release workflow creates a draft release only. No Developer ID signing, notarization, sandbox or App Store packaging is configured.

## Known architectural boundaries

Directory listing still materializes a complete folder snapshot; it is not incremental/streaming. Search result memory and thumbnail caches remain bounded only by the existing service implementations. The app's terminal and Git integrations are intentionally excluded from the active Core build.
