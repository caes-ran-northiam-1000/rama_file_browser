# Architecture

## Runtime shape

RBWM is a native macOS SwiftUI application. XcodeGen's project.yml is authoritative; source folders are compiled directly, with no web frontend or runtime server. UI state is owned by observable Swift models on the main actor. Filesystem, search, metadata and persistence work run in services away from the UI.

## Main boundaries

| Area | Responsibility |
|---|---|
| RBWM/Models | Plain data models, Codable session snapshots, filters, locations and activity. |
| RBWM/Services/FileSystemService | Folder enumeration, FileItem construction and filesystem error mapping. |
| RBWM/Services/FileOperations | Safe create, rename, transfer, Bin, compression, duplicate and undo primitives. |
| RBWM/Services/FileMetadataService | Read-only extended metadata retrieval for the inspector. |
| RBWM/Services/PersistenceStore | Atomic versioned JSON envelopes, legacy JSON decoding, backup and recovery notice. |
| RBWM/Services/CommentsStore | Per-folder comment JSON in private Application Support, actor serialization and advisory cross-process locking. |
| RBWM/Services/FileOperationCenter | Sequential multi-item operation lifecycle, progress and cancellation between filesystem primitives. |
| RBWM/Services/SearchService | Local search execution. |
| RBWM/Views/Shell | Window composition, selected-tab lifecycle, sidebar/inspector sizing and action routing. |
| RBWM/Views/Content | Grid/List/Columns/Gallery presentations over a tab's current snapshot. |
| RBWM/Views/Panels | Comments, metadata, batch rename and activity history. |

## Focused command capabilities

The active browser window publishes a small WindowCommandAvailability snapshot alongside its WindowActions. It is derived from the tab's selection-set count, visible-item count and whether the current location is a real folder. Menu commands use this shared snapshot to disable selection-dependent actions, single-selection actions and paste destinations consistently. The snapshot reads observable tab state only and does not construct FileItem metadata during view rendering.

## Drag and drop

The SwiftUI `FileURLBatch` Transferable carries a de-duplicated multi-selection between RBWM surfaces. Every folder destination uses the shared `FileURLDropTarget` modifier, which validates source/destination relationships before submitting the operation, rejects descendants/self-drops, and exposes a destination highlight. Browser row/card previews show the dragged count. Same-folder drops are no-ops by design; Option-drag takes the safe duplicate/copy route, while ordinary drops use the existing same-volume move or verified cross-volume move path. Custom Favorites accept folders only, ignore duplicate pins, and reorder custom favorites when a pinned folder is dropped on another custom favorite.

SwiftUI's URL proxy is not used as the full external multi-item contract. `NativeFileDragHandle` starts an AppKit `NSDraggingSession` with one `NSDraggingItem`/file-URL pasteboard writer per selected URL. The external operation mask is copy-only to keep drag-out non-destructive. This explicit handle is present in the browser's Grid/List/Columns/Gallery and Search results, plus sidebar folder rows; standard in-app multi-selection remains on the SwiftUI Transferable path.

## File operation scheduling

Each browser window owns one FileOperationCenter. Requests from clipboard, drag/drop, context-menu and toolbar entry points enter the same FIFO queue, and one batch runs at a time for that window. The center exposes active progress plus queued task titles/count to the UI. Pause and cancellation are cooperative checkpoints between complete file operations; a copy, rename, archive or Trash primitive is not interrupted halfway through. Successful items remain completed if a later item fails or the user cancels. Reversible completed mutations register their identity-checked inverse with the focused window's native UndoManager.

## Named workspaces

BrowserWorkspace stores a named collection of existing TabSnapshot values, selected tab ID and the window presentation preferences (sidebar, path bar, toolbar, hidden-file visibility, card size and corner style). WorkspaceStore persists up to 20 workspaces in a private versioned Application Support file. Saving an existing name updates it case-insensitively. Restoring recreates ordinary tabs from snapshots, places displaced non-duplicate tab IDs in Recently Closed, restores window preferences and increments a workspace revision so active directory loading is restarted even when a saved tab ID/location matches the outgoing state. No file contents or directory listings are stored.

## Window and tab state

A WindowModel represents one SwiftUI scene. It owns an ordered collection of ordinary tabs, one selected tab ID, recently closed tabs and window-level presentation preferences. Each TabModel owns its own location, navigation history, selection, view mode, sort order and filters. Tabs and windows retain independent browsing state. Versioned session schema v7 can also persist a secondary pane and the active pane side; each pane has independent navigation, search, directory watching and selection, and the active pane receives file/menu commands. Cross-pane copy/move actions enter the destination pane's operation queue.

Session schema v6 stores the ordinary tab collection, selected tab, full recently-closed tab snapshots and current tab ordering. Migration from v1-v4 keeps all stored tabs in the tab strip and discards obsolete split-pane assignments. The selected tab owns the active directory load and the window's directory watcher. Sidebar and inspector widths remain independently resizable; these are not additional browser panes.

## Persistence and change propagation

Application Support stores share one PersistenceStore actor and window-independent actor stores. JSON files are written atomically inside an envelope with schemaVersion and payload. Existing unwrapped JSON is treated as legacy schema 0; the current ISO-8601 date strategy is preserved. The store accepts only single-component filenames, uses a private 0700 directory and 0600 data files, and backs corrupt or unsupported data up atomically as .bak before returning a recovery notice.

Store actors post narrowly named notifications after mutations. Each window observes these notifications and reloads only the visible presentation that depends on the changed store. Comments are separate: versioned JSON lives under Application Support/RBWM/Comments and is keyed by a stable digest of device, inode and birth time. Older canonical-path-keyed records migrate on first read, preserving same-volume folder rename identity. A private Locks subdirectory obtains a POSIX advisory lock for cooperating processes. Legacy in-folder .rbwm-comments files are read for migration and preserved, but new comment writes never touch browsed folders.

## Filesystem safety

- New-file creation uses exclusive create rather than a check-then-create sequence.
- Transfer validation resolves source and destination symlinks before rejecting a directory transfer into its descendant.
- Copy/move destinations are allocated with case-aware filesystem existence checks and published using atomic no-replace operations. If another process wins the name between enumeration and publish, the operation retries up to seven times with a fresh name; it never replaces the competing item.
- Dragging, pasting or moving an item into its own resolved parent folder is a no-op. Duplicate payload URLs are filtered, and already-in-place clipboard items are removed from the cut list while genuine failures remain retryable.
- Batch rename checks the entire preview, verifies collisions, stages sources under unique temporary names, then finalizes destinations. If staging or finalization fails, rollback first stages every surviving item away from the rename namespace and then restores original names, allowing swaps and longer cycles to recover without transient name collisions.
- Undo restoration refuses to overwrite a new item occupying the original path.
- Compression writes to a unique hidden staging archive and only moves it to the selected final name after successful completion; a destination that appears during compression is not replaced.
- Metadata retrieval asks Foundation for resource values and file attributes but does not open document contents.

These safeguards reduce accidental data loss; filesystem races and non-cooperating third-party writers cannot be eliminated completely.

## Diagnostics export

DiagnosticsExportService creates an explicitly user-requested JSON report containing app/build and OS versions, CPU architecture/count, physical memory, feature flags, activity counts by kind, and counts of saved workspaces/recent searches. It reads activity only to aggregate kind counts and never serializes event text, location, details, search query, workspace/tab data or file contents. The user selects the destination through NSSavePanel. Warnings in the report are fixed category labels and do not include error text or filesystem paths.

## Activity history and privacy

Activity is a local bounded JSON history of at most 500 events. Action text is capped at 512 characters, paths at 4,096 characters and details at 2,048 characters, including legacy data loaded from disk. It does not store file contents or comment text. Users can filter it, export the visible filtered entries as CSV or clear the local history. CSV fields are quoted and formula-like values are neutralized for spreadsheet applications; exported paths remain sensitive local metadata.

## Build, quality and release

- scripts/ci.sh regenerates the project, validates property lists, syntax-checks shell scripts and runs ShellCheck, runs strict SwiftLint, builds with code coverage and executes unit/UI tests.
- GitHub Actions use immutable commit pins for checkout and artifact upload, disable persisted checkout credentials and scope CI permissions to repository contents read; release permissions are only used for the draft release.
- .github/workflows/ci.yml runs on Xcode 27 on macOS 27 Apple Silicon, with a separate opt-in 10k/50k performance job.
- scripts/benchmark.sh creates local performance fixtures and records Xcode metrics/results.
- scripts/release.sh verifies the tag against MARKETING_VERSION, runs CI, archives an ad-hoc signed app and creates a ZIP/checksum.
- The release workflow creates a draft release only. No Developer ID signing, notarization, sandbox or App Store packaging is configured.

## Folder storage analysis

The cancellable FolderSizeService walk counts logical bytes by file extension and retains only the eight largest regular files. Hard links remain deduplicated for allocated-byte totals; symbolic links are counted as link objects and never followed. The inspector presents a bounded top-extension breakdown and the five largest files, whose rows reveal the original item in Finder. APFS clone extent sharing is still reported as an estimate rather than exclusive physical ownership.

## Exact duplicate discovery

DuplicateFileService first groups regular files by logical size, then streams SHA-256 over same-size candidates in 1 MiB chunks. It opens candidates with O_NOFOLLOW, verifies device/inode/size and modification/change timestamps around the read, skips symbolic links and packages, and de-duplicates hard links by device/inode. The scan is cancellable and capped at 100,000 examined regular files. The inspector sheet is read-only: it reports exact duplicate groups and additional duplicate logical bytes, and reveals paths in Finder without deleting or moving anything.

## Search presentation and keyboard focus

Search execution stays in `SearchService` and the observable, cancellable `SearchModel`; Inline and External are presentation choices, not separate search engines. Inline replaces the current browser content with the shared streaming Search panel and retains current-folder/recursive/Spotlight scope controls. External presents the same panel in a resizable Search window. The preference is stored under `rbwm.search.mode` in UserDefaults via AppStorage; legacy installs default to External. The toolbar, Options panel and Command–F entry point share the mode router. Editable fields publish focused-value state so file/navigation commands do not consume text-entry shortcuts; browser views own selection navigation, while Undo/Redo stay on the native UndoManager.

## Search history

SearchHistoryStore persists up to 30 completed search requests in a private, versioned Application Support JSON file. Entries contain the query, root URL, scope and content/natural-language options only; they do not contain matched file lists or document contents. Equivalent requests are de-duplicated and moved to the front. Search windows observe a cross-window notification, can clear the history, and reopen a request in the same Search panel or a new window when its root differs.

## Finder metadata and filters

Finder tags are read with the file item resource-value snapshot and carried as immutable metadata through Grid, List, Columns and Gallery. Context-menu state uses the snapshot rather than performing synchronous disk reads while a menu is rendered. Tag mutations write native Finder tag names through URL resource values and preserve tags not targeted by the action. A context-menu action applies to the entire current multi-selection when the clicked row is already selected: the tag is added to all when at least one item lacks it, otherwise removed from all. Bulk updates run through the per-window operation queue and preserve successful results when individual files fail. The tab's optional Finder-tag filter matches any selected tag; that tag group is AND-combined with type, date, size, Git and comment filters. Missing fields in older persisted FilterSet values decode as no tag filter.

## Search and large-folder work

Global search distinguishes a successful empty Spotlight result from an unavailable Spotlight process. Only the unavailable/error case triggers the local home-directory fallback; an empty successful result returns immediately instead of starting an unnecessary full tree walk. Filtering computes calendar cutoffs once per listing. Git-status sort ranks are computed once per item before the comparator runs.

The performance suite measures 10k/50k directory listing, 10k/50k ordinary sorting, 50k Git-status sorting and 50k filtering. These are measurement tests, not hard-coded time budgets: hardware, storage, Spotlight indexing and runner load vary. Direct-folder enumeration emits bounded batches with awaited callback back-pressure and early UI publication. The tab still accumulates a complete FileItem snapshot, and each coalesced presentation update performs a full sort/filter pass; an indexed incremental presentation store remains future work.

## Known architectural boundaries

Directory listing uses a cancellable direct-child enumerator that emits bounded batches. The active tab publishes the first batch and coalesces later snapshots while the scan continues; cancellation is propagated to the worker. The FileItem snapshot and each prepared sorted/filtered snapshot still scale with directory size, and repeated published snapshots still trigger a complete preparation pass. Active-folder polling adapts to the volume: local disks use a 2-second/2,000-entry profile, removable volumes 5 seconds/500 entries, and network volumes 10 seconds/250 entries. Search result memory is bounded by service limits; thumbnails use the existing bounded cache. The embedded terminal is excluded; Git status and its panel are active. Git status is refreshed for the active tab and the Git panel performs repository operations only on explicit user actions.


## Handoff service extensions

The Git layer now has dedicated QuickOpenIndexCache, GitWorktreeService, GitFileHistoryService, GitDiffPolicy and a read-only GitHubStatusService. The tracked Quick Open index is keyed by Git's index-file fingerprint; untracked/excluded results are re-queried so ignore changes and new files remain visible.

The inspector delegates expensive recursive folder size and large text preview to cancellable utility-priority services. Large text indexing stores sparse line offsets rather than the whole file. ZIP inspection validates central/local metadata and path/type/expansion limits before extraction into private staging.

RemoteStorageProvider is a separate read-only contract. Its SFTPReadOnlyProvider delegates transport and authentication to the system OpenSSH client and the user's existing SSH agent/configuration. Workspace Tools exposes a separate remote browser for listing, navigation, metadata, local paging, cancellation and disconnect. It is not represented as a local Location and is not connected to the local file-operation center; no remote download or mutation API is exposed.

## Explicitly unchanged performance architecture

The current Foundation directory enumerator, complete per-tab snapshots, sort/filter publication semantics and hybrid directory watcher remain. They are change-gated on Instruments and same-machine A/B evidence. This is deliberate: enumeration, snapshot virtualization or watcher replacement can alter file metadata, folder-first order, Git rank, selection, scroll anchoring and cancellation semantics.


Quick Open's tracked-path index cache is capped at 16 repositories. Successful reads refresh an access sequence; insertion beyond the limit evicts the least recently used repository. Untracked paths remain uncached and are enumerated per query so ignore-rule changes stay current.
