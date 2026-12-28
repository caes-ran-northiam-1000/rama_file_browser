# Changes: hardening pass

## 2026-12-28 — Speed and interaction-flow optimization

- Moved search filter application, relevance ranking, facet aggregation and alternate sorting into a cancellable utility task. A result revision tracks streamed SearchModel batches; each view update consumes one prepared presentation snapshot instead of rerunning rank/facet work from multiple computed properties on the main actor.

- Removed repeated whole-selection filtering/deduplication from every visible Grid, List, Columns, Gallery and Search row. Each presentation now prepares one reusable drag-selection payload and performs constant-time path membership per item.
- Cached decoded cut-clipboard paths by serialized clipboard state and pasteboard generation, avoiding repeated string splitting and linear path scans while rendering large lists.
- Kept Quick Look thumbnails as bounded cached CGImages, eliminating the intermediate PNG encode/decode cycle before SwiftUI rendering.
- Reused a static file-resource-key Set and stopped requesting unused creation-date metadata during normal browser listings.
- Captured Search table sorting and drag payload selection once per table update. Added opt-in 50k-row microbenchmarks for drag and cut-state lookup.
- Extracted About preference presentation helpers out of the main SettingsView type to clear the strict SwiftLint type-body-length failure on the previous branch head. Real-world timing and Instruments traces remain to be recorded on the target Mac.

## 2026-12-28 — Drag/drop, search modes and keyboard workflow

- Added a persisted Inline/External Search Mode setting. Toolbar, Options-panel and Command–F entry points use the same router; Inline reuses cancellable streaming SearchModel/SearchService with an in-pane query field, current-folder/recursive/global scope, focus, Escape, loading/error states and result keyboard navigation.
- Added a shared destination-aware drop modifier with self/descendant validation, move/copy affordance, invalid-drop feedback and per-folder destinations across browser and search surfaces. Favorites accept folders only; custom favorites keep their existing reorder behavior and duplicate pins remain no-ops.
- Added count-aware drag previews, Option-drag copy and same-folder non-destructive duplication. Existing collision review, no-replace publication and cross-volume verification remain the filesystem execution path.
- Added AppKit multi-item drag-out using one NSDraggingItem per selected URL. External drags are copy-only and use an explicit handle to preserve the existing SwiftUI in-app multi-selection gesture.
- Added cut-state tracking with pasteboard-generation validation and dimmed source items, plus stale-state recovery when clipboard restoration fails.
- Corrected Cmd+O to open the selection, moved the folder picker to Cmd+Option+O, assigned F2 to rename, added Escape-to-clear selection and text-field/modal focus scoping, and completed keyboard navigation across Grid, List, Columns, Gallery and Search.
- Registered Favorite and pinned-item changes with the native UndoManager using state checks; filesystem operations continue to use the existing identity-checked durable undo journal.
- Added regression tests for Search Mode settings persistence and cut-clipboard generation/path tracking. Active-pane routing now covers the toolbar, Cmd-F and Options panel. Native macOS drag sessions and filesystem UI gestures still require the documented hands-on macOS 27 pass.

## 2026-12-27 — Duplicate-results view binding

- Updated the duplicate-results sheet to instantiate the extracted `DuplicateGroupsList` component using its `groups` input, correcting the unresolved helper reference reported by CI.

## 2026-12-27 — Lint cleanup

- Removed the two extra blank-line violations detected by SwiftLint in the duplicate-results view and safe destination-name helper.

## 2026-12-27 — Bounded collision-safe name allocation

- Replaced full destination-directory name sets with lstat point-lookups for duplicate, archive, transfer and new text-file naming.
- Preserved atomic no-replace publication and added bounded retries for races where another process claims a destination.
- Covered case-variant collisions on case-insensitive volumes and dangling-symlink names.
- Added an explicit display name to duplicate-file candidates so the duplicate-results UI binds to a defined model property.

## 2026-12-27 — Duplicate-sheet type checking and accessibility-test isolation

- Decomposed the nested duplicate-results SwiftUI list into group, header and file-row views to make type checking tractable while preserving presentation and actions.
- Main-actor isolated the accessibility UI-test class, migrated it to async XCTest setup/teardown and replaced XCUI assertion autoclosures with eager-value assertions.

## 2026-12-27 — Undo identity and search bounds

- Added filesystem change time to file identity and recursive undo snapshots, with coverage for same-size edits that restore their original modification timestamp.
- Made current-folder search use the same cancellable, metadata-aware directory enumerator as folder browsing rather than collecting every child URL first.
- Corrected truncation signaling across current-folder, recursive and Spotlight search so an exact result cap is not marked truncated unless another matching item is found.

## 2026-12-27 — Full UI-test actor isolation

- Isolated the complete XCUI smoke-test case on the main actor and migrated setup/teardown to XCTest's async overrides.
- Replaced assertion autoclosures with eager typed wrappers so UI element reads stay on the main actor.
- Replaced live-XCUI NSPredicate polling with bounded main-actor frame and tab-count polling.

## 2026-12-27 — UI smoke-test concurrency

- Isolated the new UI automation flows to the main actor and moved XCUI reads out of XCTest autoclosures.
- Replaced an unisolated NSPredicate closure that queried live XCUI state with a bounded main-actor tab-count wait.

## 2026-12-27 — Complete queued-operation migration and search limits

- Migrated the Finder-tag multi-selection workflow to the immutable per-batch result, removing the last stale Boolean queue contract and shared-progress race.
- Made zero or negative `SearchService.stream` limits finish immediately without enumerating or launching Spotlight; added tests for both boundaries.

## 2026-12-27 — Batch-scoped file-operation outcomes

- Changed the FIFO operation queue to return an immutable terminal snapshot for each awaited batch, independent of the shared live progress banner.
- Updated duplicate, compress, copy, trash and move workflows to use their own result for refresh decisions and error reporting, including cancellation with earlier per-item failures.
- Added a deterministic queue-handoff regression test that holds the next batch active while validating the preceding batch's completion result.

## 2026-12-27 — UI coverage for new integrated workflows

- Added UI regression coverage for named workspace save/restore, Search-window recent query history and Settings diagnostics export entry point.
- Added stable accessibility identifiers for workspace save naming, the Workspaces menu, Recent Searches and diagnostics export.

## 2026-12-27 — Privacy-safe diagnostics export

- Added a user-initiated diagnostics JSON export with app/OS/build details, CPU/memory, feature flags and aggregate activity/workspace/search-history counts.
- Explicitly omitted filenames, paths, activity text/details, search query strings, comments, credentials, workspace/tab snapshots and document contents.
- Added regression tests that seed private markers into local activity/search/workspace data and verify none are present in the report.

## 2026-12-27 — Named browser workspaces

- Added a local library of up to 20 named workspaces using existing TabSnapshot values, including per-tab location/history/selection/view/sort/filter state and selected tab.
- Added Save/Restore/Delete controls in the toolbar Options panel, duplicate-name update semantics, and bounded Recently Closed preservation during restore.
- Added workspace persistence, limit, deletion, and restore/reload regression coverage.

## 2026-12-27 — Search history and query reuse

- Added private persistent search history shared by standalone and inline Search panels, capped at 30 completed queries.
- Stored query/root/scope/content options only, de-duplicated equivalent requests and supported reopen-in-place or open-in-new-window when the root differs.
- Added cross-window update notifications, Clear Search History, and tests for persistence, deduplication, option distinctions, bounds and clear.

## 2026-12-27 — Full-stack integration follow-through

- Promoted Finder tags into FileItem metadata and the shared filter pipeline; tag selection is OR within the Finder-tag group and AND across other filter groups.
- Replaced concurrent file-operation rejection with a per-window FIFO queue, displayed queued counts, and retained pause/resume/cancel checkpoints between complete filesystem items.
- Added focused-window command capabilities so menu commands disable when selection cardinality or folder destination requirements are not met.
- Added cancellable folder storage breakdowns and exact-content duplicate discovery. Duplicate scanning streams SHA-256, verifies file identity and timestamps, excludes symlinks/hardlinks, applies a 100,000-file cap, and remains read-only.
- Added Finder-tag context-menu refresh and local Activity History recording after tag mutations.
- Extended Finder tag actions to the current multi-selection with consistent add-all/remove-all semantics, queued progress, partial-failure reporting and one activity event per batch.
- Added safe case-aware transfer-name allocation and bounded retry for no-replace publication races; case-sensitive and case-insensitive behavior now has regression coverage.
- Made same-folder move/drop/cut-paste a no-op, de-duplicated drag payloads, and preserved retryable failures in mixed clipboard batches.
- Added a read-only duplicate results sheet that estimates additional logical bytes rather than promising physical space recovery.

Latest macOS build/test verification is pending; source changes and regression tests are committed independently of any CI pass claim.

## 2026-12-27 — Integrated interaction and native file workflow pass

- Fixed the strict Swift compiler error in the ejectable-volume sidebar indicator found by macOS CI run #155.
- Mounted the operation banner in the main browser and added pause/resume/cancel controls. Pausing takes effect between filesystem items; cancellation wakes a paused batch and preserves completed work.
- Added native Finder tag read/toggle/clear actions and Open With application discovery to item context menus, routed through the shared file-action handler.
- Added live filtering to the central Shortcuts catalogue by action name and key combination.
- Added regression tests for pause/resume and cancellation while paused, plus Finder tag metadata operations.

Manual macOS acceptance remains required for alternate-application launching, Finder metadata propagation, cross-window interactions, accessibility and live filesystem behavior.


## Stage 2 — Integration and application completion

- Reconnected the Git Core UI and service, active-tab status refresh, Git-aware list sorting, executable-path override and repository operation panel.
- Upgraded recently-closed tabs to full snapshots; added reopen and tab reordering controls; bumped session schema to v6.
- Replaced one-way file undo closures with identity-checked inverse commands for repeatable Undo/Redo. Batch rename and folder-comment moves now compose with file-operation undo.
- Migrated comments from path-only keys to stable filesystem identity, including legacy path-store migration and cross-volume comment-record relocation.
- Added Gallery mode with large preview, lazy thumbnail filmstrip, metadata, Quick Look and keyboard navigation.
- Made folder listing use a cancellable direct-child enumerator without an intermediate full URL array; refreshed Git state on settings and folder-change notifications.
- Preserved failed clipboard items after partial cut/move and tracked per-item success after partial duplicate/move/compress operations.

## Stage 1 — Core reliability and workflow

- Fixed the Spotlight streaming parser so malformed UTF-8 filename records are consumed and skipped instead of leaving the reader's byte cursor stationary.
- Changed active-folder fingerprint polling to lazily enumerate only the first 2,001 direct children before abandoning polling for larger folders; the worker now honors cancellation.
- Restored a discoverable, labelled pane resize handle and its pointer affordance.
- Reintroduced a compact tab strip with visible selection, close and new-tab controls; the tab/session model is now reachable from the main window.
- Added regression coverage for malformed Spotlight output, the large-folder polling cutoff and tab switching/closing.
- Enabled push CI on further_development. The 10k/50k performance job is explicitly opt-in through workflow_dispatch.
- Reconciled comments documentation with the implementation: new comments live in the private per-Mac Application Support store; legacy .rbwm-comments files are migration-only inputs.

Nineteen changes across data safety, file operations, UI responsiveness, search, code health, and build.

## Data integrity
1. **Backups never overwrite the last good copy.** Corrupt loads write a timestamped `.bak`, and the three newest are kept (`PersistenceStore`).
2. **Newer-version files are never overwritten.** `save` refuses with `blockedByNewerVersion`, so a downgrade cannot destroy data (`PersistenceStore`).
3. **Comment ownership uses a per-install ID.** Login names are display names only (`CommentIdentity`, `CommentsStore`).
4. **Comments stay out of browsed folders.** New comments live in private Application Support JSON keyed by device/inode/birth time. Older path-keyed records migrate on first read; legacy `.rbwm-comments` files are read-only migration inputs and are never deleted.

## File operations
6. **No-replace renames.** `renamex_np(RENAME_EXCL)` makes the check and move atomic on one volume (`FileOperations.moveWithoutReplacing`).
7. **Verified cross-volume moves.** The copy's entry count and byte total must match the source before the original is trashed. A mismatch removes the copy and keeps the original (`verifyCopy`).
8. **Undo checks identity.** Undo of create, duplicate, compress, copy, and move trashes an item only if its device, inode, and birth time still match (`trashIfUnchanged`).

## UI and responsiveness
9. **Address bar check is off the main actor.** The existence check runs in a detached task (`BrowserToolbar`).
10. **Opened URLs are classified off the main actor** (`MainView+Lifecycle.handleOpenURLs`).
11. **Sidebar display names are computed once** when volumes and favorites load (`SidebarView`).
13. **Visible entries are re-checked every two seconds** for in-place edits the directory watch cannot see. Folders over 2,000 entries are skipped (`DirectoryFingerprint`, `startDirectoryPolling`).

## Search
12. **Heavy folders are skipped in recursive search** (`.git`, `node_modules`, `.build`, `DerivedData`) unless the search term names the folder.

## Code health and tests
14. **Dead panels removed:** `GitPanel.swift` and `TerminalDrawer.swift`, along with their exclusions in `project.yml`.
15. **Failures in persistence, comments, and cleanup are logged** with `os.Logger`. Best-effort reads in search stay silent by design.
16. **User-facing literals are localized,** and a SwiftLint rule blocks new bare literals in `showErrorMessage`, `statusMessage`, and `alertMessage`.
17. **Feature flags are injectable.** `FilterSetFiltering.apply` and `FilterSet.hasNoActiveFilters` take the flags as parameters, so tests check both states explicitly.

## Build and performance
18. **Pre-build lint fails when SwiftLint is missing,** matching `ci.sh`.
19. **Performance budgets fail the run.** Listing 10k and 50k items and sorting 10k items have time limits, overridable with `RBWM_PERF_MAX_*_SECONDS`. `benchmark.sh` runs this suite, so a regression fails it.

## Behavior changes to review
- **Comments on renamed or moved folders.** Device/inode/birth-time identity preserves comments across same-volume renames and moves. RBWM-managed cross-volume folder transfers move the private comments record as part of the operation and its undo/redo; an external cross-volume move cannot be paired with that transaction automatically.
- **Existing comments are read-only for their original authors.** They were keyed by login name. Ownership now uses the install ID, so old comments cannot be edited or deleted. Accepting login-name ownership for legacy comments would reintroduce spoofing.
- **Comments are local to each Mac.** They do not sync with a folder through Dropbox, iCloud or Git. Legacy in-folder comment files remain migration inputs only.
- **Files from newer builds block saves.** The app keeps loading defaults and shows the reset notice, but it will not save over the newer file until that file is removed or the app is updated.
- **Recursive search skips build and dependency folders** unless the search names them.
- **Polling cost.** Active-folder fingerprint checks adapt by volume: local volumes use a 2-second/2,000-entry limit, removable volumes 5 seconds/500 entries, and network volumes 10 seconds/250 entries. Larger folders skip fingerprint polling and rely on filesystem events/manual refresh.

## Not verified here
This pass was edited and checked without Xcode. Every changed Swift file parses with a Swift grammar (tree-sitter), and the two errors that remain also exist in the original code. Run `scripts/ci.sh` on macOS before relying on it. The performance budgets are conservative starting values and should be calibrated on reference hardware.


## 2026-12-26 — alfa handoff master pass

Added Quick Open tracked-index caching, developer search syntax, folder-size calculation, sparse large-file preview, ZIP archive inspection/extraction safeguards, diff limits/responsive sheets, safe Git worktrees, per-file history/blame, read-only GitHub PR/check status and the read-only OpenSSH SFTP prototype.

Added targeted service/UI/performance test coverage, branch-specific macOS CI, repeatable three-pass performance automation, and accessibility/profiling/remote-storage acceptance documents. macOS test execution, Instruments, VoiceOver, live SFTP integration and target-volume measurements remain pending the dedicated environment and are not recorded as completed.


## 2026-12-26 — follow-up hardening

- Wired the preserved-session recovery notice and byte-preserving Save Recovery Copy action into the main window, with UI coverage for future-version session data.
- Added tab order/selection relaunch UI coverage and paged Git history/blame.
- Added exact ZIP post-extraction tree verification and protected worktree removal when ignored files are present.
- Added bounded LRU eviction for Quick Open's tracked index cache.
- Narrowed SwiftLint suppressions to individual declarations and corrected the first macOS 26 strict-lint findings. The latest CI status is recorded in PROJECT_STATUS.md; no passing build is claimed until a complete run finishes.
 
## 2026-12-26 — front-end motion pass

- Added a shared motion vocabulary with short ease and spring timings for selection, hover, content, disclosure, panel and feedback changes.
- Added a system Reduce Motion-aware animation modifier and a root transaction that disables non-essential animation throughout the browser when Reduce Motion is enabled.
- Animated view-mode and search transitions, sidebar and inspector presence, inspector content switches, sidebar disclosures, Miller-column navigation, selected cards/rows/tabs, Gallery previews and thumbnails, path-bar editing, active filter feedback, Quick Open states, comments editing/replies, Activity History empty/list changes and file-operation progress/banner feedback.
- Kept large result collections free from per-row insertion choreography to avoid unnecessary movement during bulk directory refreshes.
- Manual macOS visual, keyboard and Reduce Motion acceptance remains required; implementation is not considered a CI pass until the workflow completes.

## 2026-12-27 — Swift 6 test-target concurrency correction

- Made the Finder-tag test URLs mutable at the call sites that invoke URL's mutating `setResourceValues` API.
- Replaced the folder-size progress test's captured mutable local with a lock-protected, Sendable recorder, preserving the final-progress assertion without a Swift 6 data-race diagnostic.
- These changes address the three test-target compiler errors reported by macOS CI run #189. A fresh macOS CI run is still required to establish the result.


## 2026-12-28 — Personal workflow and standalone workspace redesign

- Added a Git diff presentation preference: render changes inline in the Git panel or open a dedicated diff window. The independent viewer supports unified and side-by-side layouts.
- Reworked the tab button into a card-based tab manager with selection, close, reorder, close-other/close-to-right, reopen-closed and detach-to-window actions.
- Expanded Search into a standalone file-search surface with persistent List/Grid layouts, result sorting, selection actions, refined result cards, facets and grouped context menus.
- Reorganized file and folder context menus into named operation groups. Restyled the Options and View Options panels with consistent card treatment and explicit close controls.
- Promoted Pin Me to its own browser window. It reuses Rama's complete tab/navigation/file-operation system and adds pinned-item statistics, an independent whole-Mac lexical search entry point, a back-to-pins action and Open in Rama.
- Added focused tests for diff preferences, search presentation choices and standalone window value serialization.

These changes are source and test updates on branch 1000. macOS 27 / Xcode 27 CI plus interactive acceptance remain required; compilation and runtime success are not inferred from the added source.


## 2026-12-28 — Final workflow integration pass

- Enforced binary/size/line limits for both unified and side-by-side Git diff windows; retained the explicit empty-diff state.
- Split durable operation schemas, journal persistence and inverse execution into focused source files, preserving the existing journal format and recovery behavior.
- Simplified native Undo outcome context and reduced SwiftLint hotspots; extracted the browser operation banner and tab-card context actions.
- Kept Options-panel sheets anchored while presenting, corrected the Pin Me sidebar context action, and routed Pin Me's whole-Mac search results through its own browser tab so folders open in that same standalone workspace.
- Preserved tab identity through reorder and aligned Pin Me statistics with the view being shown.

Automated verification is pending the macOS 27 / Xcode 27 workflow for the final commit.
