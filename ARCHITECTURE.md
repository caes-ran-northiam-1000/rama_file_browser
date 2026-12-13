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
| RBWM/Views/Shell | Window composition, selected-tab lifecycle, sidebar/inspector sizing and action routing. |
| RBWM/Views/Content | Grid/List/Columns presentations over a tab's current snapshot. |
| RBWM/Views/Panels | Comments, metadata, duplicate results, batch rename and activity history. |

## Window and tab state

A WindowModel represents one SwiftUI scene. It owns an ordered collection of ordinary tabs, one selected tab ID, recently closed tabs and window-level presentation preferences. Each TabModel owns its own location, navigation history, selection, view mode, sort order and filters. Multiple folders are handled through independent tabs and windows; split-pane browsing and its associated focus/assignment state are intentionally absent.

Session schema v4 stores the ordinary tab collection and selected tab. Migration from v1-v3 keeps all stored tabs in the tab strip and discards obsolete split-pane assignments. The selected tab owns the active directory load and the window's directory watcher. Sidebar and inspector widths remain independently resizable; these are not additional browser panes.

## Persistence and change propagation

Application Support stores share one PersistenceStore actor and window-independent actor stores. JSON files are written atomically inside an envelope with schemaVersion and payload. Existing unwrapped JSON is treated as legacy schema 0; the current ISO-8601 date strategy is preserved. The store accepts only single-component filenames, uses a private 0700 directory and 0600 data files, and backs corrupt or unsupported data up atomically as .bak before returning a recovery notice.

Store actors post narrowly named notifications after mutations. Each window observes these notifications and reloads only the visible presentation that depends on the changed store. Comments are separate: their data stays in the containing folder and a deterministic folder key under Application Support obtains a POSIX advisory lock for cooperating processes.

## Filesystem safety

- New-file creation uses exclusive create rather than a check-then-create sequence.
- Transfer validation resolves source and destination symlinks before rejecting a directory transfer into its descendant.
- Batch rename checks the entire preview, verifies collisions, stages sources under unique temporary names, then finalizes destinations. If staging or finalization fails, rollback first stages every surviving item away from the rename namespace and then restores original names, allowing swaps and longer cycles to recover without transient name collisions.
- Undo restoration refuses to overwrite a new item occupying the original path.
- Duplicate detection never modifies content and hashes in bounded chunks rather than loading whole files into memory. It checks file type, size and modification date before and after hashing and rejects files that visibly change during the scan.
- Compression writes to a unique hidden staging archive and only moves it to the selected final name after successful completion; a destination that appears during compression is not replaced.
- The duplicate scan omits package descendants and symbolic links; hidden files follow the current preference.
- Metadata retrieval asks Foundation for resource values and file attributes but does not open document contents.

These safeguards reduce accidental data loss; filesystem races and non-cooperating third-party writers cannot be eliminated completely.

## Activity history and privacy

Activity is a local bounded JSON history of at most 500 events. Action text is capped at 512 characters, paths at 4,096 characters and details at 2,048 characters, including legacy data loaded from disk. It does not store file contents or comment text. Users can filter it, export the visible filtered entries as CSV or clear the local history. CSV fields are quoted and formula-like values are neutralized for spreadsheet applications; exported paths remain sensitive local metadata.

## Build, quality and release

- scripts/ci.sh regenerates the project, validates property lists, syntax-checks shell scripts and runs ShellCheck, runs strict SwiftLint, builds with code coverage and executes unit/UI tests.
- GitHub Actions use immutable commit pins for checkout and artifact upload, disable persisted checkout credentials and scope CI permissions to repository contents read; release permissions are only used for the draft release.
- .github/workflows/ci.yml runs on macOS 26 Apple Silicon and Intel, with a separate opt-in 10k/50k performance job.
- scripts/benchmark.sh creates local performance fixtures and records Xcode metrics/results.
- scripts/release.sh verifies the tag against MARKETING_VERSION, runs CI, archives an ad-hoc signed app and creates a ZIP/checksum.
- The release workflow creates a draft release only. No Developer ID signing, notarization, sandbox or App Store packaging is configured.

## Search and large-folder work

Global search distinguishes a successful empty Spotlight result from an unavailable Spotlight process. Only the unavailable/error case triggers the local home-directory fallback; an empty successful result returns immediately instead of starting an unnecessary full tree walk. Filtering computes calendar cutoffs and Finder tag labels once per listing. Git-status sort ranks are computed once per item before the comparator runs.

The performance suite measures 10k/50k directory listing, 10k/50k ordinary sorting, 50k Git-status sorting and 50k filtering. These are measurement tests, not hard-coded time budgets: hardware, storage, Spotlight indexing and runner load vary. Directory listings and presentation snapshots still materialize complete arrays.

## Known architectural boundaries

Directory listing still materializes a complete folder snapshot; it is not incremental/streaming. Search result memory and thumbnail caches remain bounded only by the existing service implementations. The embedded terminal and Git integrations are intentionally excluded from the active Core build; the external Terminal.app folder launcher remains active.
