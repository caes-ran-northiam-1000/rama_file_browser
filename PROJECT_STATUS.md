# RBWM project status

## Platform baseline

- Minimum deployment target: **macOS 27.0** in both project.yml and Info.plist.
- The source compatibility baseline is macOS 27.0. Hosted verification uses the Xcode 27 toolchain and macOS 27 SDK.
- Apple deployment targets define a minimum, not a maximum. The build is not artificially blocked on later macOS releases.

## Implementation inventory

| Milestone | Implementation status | Main implementation |
|---|---|---|
| M0 — Project setup | Implemented in source; CI execution pending | XcodeGen project without active external Swift packages, assets, app entry, app metadata, strict lint/build/test scripts and GitHub Actions CI. |
| M1 — Window and browsing | Implemented in source; manual verification required | Window shell, sidebar, mounted volumes, favorites, path bar, navigation history, loading/error states, file listing and debounced directory watcher. |
| M2 — Visual quality | Implemented in source; design comparison pending | Squircle cards, folder/file sections, semantic light/dark colors, generated app icon, card size/corner presets, adjustable text scaling, and a restrained shared motion system for selection, navigation, view, panel, preview, disclosure and feedback transitions. System Reduce Motion suppresses non-essential animations. Exact visual sign-off needs the missing design reference. |
| M3 — Tabs and windows | Implemented in source; macOS UI verification required | Independent multi-tab navigation, per-tab state snapshots, closed-tab restoration, per-window sessions, named reusable workspaces, and a persisted dual-pane workspace with independent pane navigation, selection and view state. Session schema v7 accepts versions 1–7 and stores the secondary-pane snapshot and active pane. |
| M4 — File operations | Expanded in source; macOS workflow verification required | Create, rename, duplicate, copy/move, Bin, case-aware collision handling, cross-volume safety, staged batch rename, comments migration and filesystem watching. A process-wide FIFO queue and shared UndoManager coordinate all browser windows within the current process. Copy/duplicate/cross-volume move byte progress uses native macOS copyfile write callbacks; the operation banner presents byte-weighted progress, throughput and ETA. Conflict review supports Keep both, Skip, Replace with Bin preservation, and compatible ordinary-folder merge. Bookmark-backed copy-job recovery stores source-tree metadata fingerprints and destination-folder identity; only untouched pending items resume after source, subtree and bookmark revalidation, while ambiguous/in-flight items receive item-specific reasons and Finder reveal actions. The durable allow-listed Undo/Redo journal covers rename, same/cross-volume move, copy, duplicate, compress/archive, create, Trash and supported replacement transactions. It writes an applying intent before filesystem mutation, validates item/parent identity, and makes interrupted transitions review-only. Journal mutations are serialized across reentrant actor awaits; failed writes restore the previous in-memory snapshot, active/review records are protected from history pruning, and the persistence layer atomically writes then synchronizes file/directory metadata with a full-storage-flush attempt. Corrupt or newer journals are not replaced with empty state. Recursive folder merge is journaled as independent child-copy items where eligible, with per-item recovery/undo rather than one atomic all-or-nothing merge inverse; non-serializable comments/color composites remain session-only. Recovery is accessible from Tools. Current-head CI and manual macOS workflows remain unverified. |
| M5 — Terminal | External launch implemented; embedded terminal disabled | Toolbar `T` action opens the active folder in Terminal.app through `/usr/bin/open`; embedded SwiftTerm/PTY drawer source is excluded from the active target. |
| M6 — Git | Enabled in Core; macOS repository workflow verification required | Git status service, active-tab refresh, list sorting, right-side Git panel, executable-path override, stage/unstage/commit, fast-forward-only pull and push are wired. The embedded terminal remains disabled. |
| M7 — Comments | Implemented in source; multi-process and user workflow verification required | Per-folder comments in private per-Mac Application Support JSON keyed by device/inode/birth time, replies, oldest-first display, owner-only edit/delete, item-rename migration and advisory process lock. Same-volume containing-folder rename/move preserves comment identity; cross-volume relocation is handled by the folder-transfer transaction. |
| M8 — Menus and shortcuts | Implemented in source; manual shortcut verification required | Menu commands, centralized shortcut registry with uniqueness test, searchable Shortcuts settings catalogue, native Open With and single-item and multi-selection Finder tag actions and Finder-tag filters, context menus, file-opening panel and Finder Services entry. |
| M9 — Alternate views | Implemented in source; visual verification required | Grid, List, Columns and Gallery, shared sorting, selection, context actions, lazy Quick Look thumbnails and Gallery filmstrip navigation. |
| M10 — Search and filters | Implemented in source; Spotlight verification required | Current-folder, recursive and Spotlight search; opt-in bounded local UTF-8 text search and Spotlight indexed-content search; hidden-file option; type/date/size/Finder-tag/comment filters; recent and persistent search history; explainable search ranking and live Type/Folder/Modified/Tag facets; and multi-root Smart Folders with refresh-on-open resolution. |
| M11 — Quick Actions, Activity and Settings | Implemented in source; manual verification required | Settings tabs and privacy-safe diagnostics export, live card/text/hidden-file updates, user-authored shell actions, 500-entry activity history with bounded text/details, search/type filter/formula-neutralized CSV export/clear and inspector. |
| M12 — System integration and release | Partially implemented by design | App icon, URL/file open handling, Finder Service registration, personal-use build settings, ad-hoc archive and draft release workflow. Notarization, App Store packaging and sandboxed distribution remain out of scope. |
| M13 — Advanced file management | Implemented in source; macOS verification required | Extended metadata inspector, expanded activity history and cancellable folder storage analysis with top file-type usage, largest-file Finder reveal and read-only exact-duplicate discovery. |
| M14 — Production quality | Automation authored; latest macOS 27 CI and manual sweeps pending | macOS 27 / Xcode 27 Apple Silicon CI, opt-in accessibility UI tests, 10k/50k listing/sort measurements, release script and project documentation. Earlier run #207 stopped at a single SwiftLint trailing-newline violation before Xcode compilation; the formatting fix and subsequent batch-append regression test have since been committed. Additional scan-identity and fail-closed hash hardening is also committed. Do not mark this head verified until its own complete build, unit and UI test run passes. |

## Safety characteristics

- File removal uses the macOS Bin; there is no permanent-delete action in the browser.
- Batch rename validates the preview, stages sources through temporary names and attempts rollback on failure.
- Metadata inspection reads filesystem metadata and does not read the underlying document contents.
- Git discard is limited to tracked working-tree changes. Untracked items are moved to the Bin after confirmation. git clean is never invoked.
- Git Pull is fast-forward only.
- Cross-volume moves copy first and only then attempt to send the original to the Bin. Unknown volume IDs are treated conservatively as cross-volume.
- Custom Quick Actions run with the current user's permissions. Settings explicitly warns that user-authored commands can access local files and accounts.
- The app does not use a remote service or database for normal browsing and metadata functions.

## Verification boundary

The historical project notes record a local macOS 27.3 Debug build observation of 78.9 MB idle and 189.4 MB while browsing a 50,000-file fixture, and a historical CI pass of 119 unit tests and 4 UI tests. These are earlier observations, not measurements or test results for the current Batches 1–6 head.

The first completed alfa workflow run (#93, commit 671eb911) failed at strict SwiftLint with 35 findings before Xcode compilation or tests began. Those findings were addressed with declaration-scoped lint corrections and source refactoring in commit 4856983c. The macOS 26 workflow for that follow-up was queued as run #94; this is not a passing build. Do not treat source inspection or workflow configuration as verification. Record the final commit SHA, runner architecture, Xcode version, test counts, result-bundle artifact and performance metrics in TESTING.md only after a complete run succeeds.

Directory loading now uses cancellable, back-pressured direct-child batches. The first page is published immediately, subsequent snapshots are coalesced, and navigation cancellation stops the enumerator. The active tab still accumulates a complete FileItem snapshot, but progressive batches now append without re-copying the accumulated enumeration and presentation filtering/sorting incrementally processes appended ranges when presentation options are unchanged. An indexed collection model and full virtualization remain unimplemented. Volume fingerprint polling now adapts its interval and entry cap for local, removable and network storage. The 10k/50k performance jobs are measurement harnesses, not a performance claim until results are recorded.

Run xcodegen generate and ./scripts/ci.sh on macOS 27.0+ before relying on the final bundle. The generated project.pbxproj and per-user Xcode state are regenerated from project.yml.

## External references not present in the project

The supplied notes refer to rbwm_file_browser_design.txt v1.1 and Coding Agent Brief v3, but those source documents were not included in the original upload. The structure and decisions in this project follow the available notes; exact mockup fidelity and specification-by-specification reconciliation cannot be independently completed without those references.


## Latest hardening pass (caes)

Stage 1 and Stage 2 source work now includes malformed-Spotlight parser handling, adaptive volume-aware directory polling, visible/accessible tab and resize controls, Control-Tab cycling, reopen/reorder controls, corrupt/future session backup and export, active Git integration with a branch-status pill, schema-v6 recently-closed tab restoration, identity-checked reversible undo/redo including batch rename and folder-comment relocation, Gallery mode, partial-batch clipboard recovery, and back-pressured progressive direct-child enumeration. Smart Folders are intentionally excluded as extra sophistication. These are implementation changes, not a claim of a passing macOS build; branch CI and manual acceptance remain the verification gate.


## alfa master handoff pass (2026-12-26)

Implementation added and queued for macOS CI:

- Quick Open tracked index cache with fresh untracked/ignore enumeration.
- Search operators `ext:`, `-ext:`, `path:`, `-path:` with quoting, escapes, and path globs.
- Folder size service with logical bytes, allocated blocks, hard-link deduplication, symlink safety and cancellation.
- Sparse-index large text file preview with bounded pages and explicit binary/encoding/stale-file errors.
- ZIP central-directory inspection, traversal/symlink/type/size validation, private staging extraction and no-overwrite semantics.
- Git diff input policy, responsive detail sheet and external file opening fallback.
- Git worktree list/create/remove with active and dirty worktree protection.
- Rename-aware per-file Git history and line blame.
- Existing-credential, read-only GitHub PR/CI status.
- Read-only SFTP prototype using system OpenSSH and the user's existing SSH authentication setup.

Verification status: source and test additions are committed separately from any claim of a passing CI run. macOS Instruments, VoiceOver, live SFTP and target-volume watcher measurements remain manual gates. See `TESTING.md` and the audit documents.


## alfa follow-up hardening (2026-12-26)

The second implementation pass also wired the preserved-session recovery notice into the main browser window. A debug-only UI-test fixture seeds future-version session JSON, the banner exposes Save Recovery Copy, and the test compares the exported bytes with the original untouched payload. UI automation also covers tab order/selection after relaunch.

Additional hardening includes paged per-file Git history/blame, exact ZIP extracted-tree verification after no-follow archive copying, ignored-file protection before worktree removal, non-empty SSH username validation, and the exact maximum-line boundary in diff policy. The Quick Open tracked-index cache is bounded to 16 repositories with least-recently-used eviction.

The current verification boundary remains unchanged: the follow-up CI is pending, and Instruments, VoiceOver, live SFTP and target-volume watcher measurements require a macOS environment. No performance, accessibility or release-readiness claim is inferred from the code additions.


## alfa operation-queue refinement (2026-12-27)

The per-window FIFO operation scheduler now returns the immutable terminal progress snapshot for the exact batch a caller awaited. Duplicate, compress, copy, trash and move workflows consume that result instead of reading shared live banner state after queue hand-off; this prevents a subsequently started batch from masking the preceding batch's completion or errors. Cancellation-with-errors and ordinary partial failures are exposed consistently to the initiating action. Queue hand-off regression coverage deliberately suspends the next batch after it becomes active while checking the previous batch's result. This source change awaits the next complete macOS CI run.


## alfa search and queue-consumer hardening (2026-12-27)

The Finder-tag multi-selection workflow now consumes the exact immutable result returned by its queued batch, including partial failures, instead of reading a later operation's shared banner state. All seven UI batch consumers use the per-batch result. Search streaming now treats zero and negative result limits as an immediate empty stream, with regression coverage, rather than doing filesystem/Spotlight work and returning a result despite a zero cap. macOS CI is required to verify this follow-up.


## alfa macOS UI-test actor isolation (2026-12-27)

The recently added tab/session, workspace, search-history and diagnostics UI smoke tests now explicitly execute their UI automation on the main actor. UI-element lookups used in XCTest autoclosures are evaluated before assertions, and asynchronous tab restoration uses an actor-isolated bounded wait helper instead of accessing XCUI state from an unisolated NSPredicate closure. This addresses strict-concurrency test-target diagnostics from CI; the next macOS run must confirm it.


## alfa UI-test concurrency correction (2026-12-27)

The full UI smoke-test case is now main-actor isolated and uses XCTest's async setup and teardown overrides. Assertions receive eagerly evaluated values through typed wrappers so XCUI actor-isolated properties are not captured by XCTest's nonisolated autoclosures. Frame-size and workspace-tab waits poll XCUI state on the main actor rather than capturing UI elements in unisolated NSPredicate closures. This supersedes the narrower method-only isolation attempt and awaits macOS CI.


## alfa undo identity and bounded search refinement (2026-12-27)

Undo identity and recursive subtree snapshots now include filesystem change time in addition to device, inode, birth time, modification time and size. A regression test performs a same-size in-place edit, restores the original modification timestamp, and verifies that the change-time identity still rejects the altered item. Current-folder search now walks the shared cancellable directory enumerator and stops as soon as a true extra match is observed instead of materializing every child URL. Recursive and Spotlight search also emit the truncated event only after discovering a match beyond the result cap. Regression coverage distinguishes exactly-at-limit results from genuinely truncated results.


## alfa build and UI-test follow-through (2026-12-27)

The duplicate-results SwiftUI list has been decomposed into dedicated group-section, header and file-row views to reduce compiler type-check complexity without changing its layout or actions. The accessibility smoke-test class is now main-actor isolated like the main smoke-test suite, uses async XCTest setup/teardown and evaluates XCUI values before passing them to assertions. These changes address the compiler and strict-concurrency blockers reported by macOS CI; a complete rerun remains required.


## alfa bounded collision-safe name allocation (2026-12-27)

Generated destinations for duplicate, compress, copy/move and new text-file operations now use filesystem point lookups rather than reading every sibling name into a Set. The lookup uses `lstat`, so it sees dangling symbolic links and honors the destination volume's actual case-sensitivity behavior. All publishing actions retain atomic no-replace operations and bounded retry when another process creates a name between lookup and publication. Duplicate file candidates expose their display name explicitly, fixing the duplicate-sheet model binding. Regression tests cover case-variant duplicate/archive names and dangling-symlink collisions.


SwiftLint cleanup after the latest CI run removed the extra blank lines in the duplicate-results view components and destination-name helper. The latest CI attempt stopped at SwiftLint before compiling or running tests; the next run is needed for full validation.


## alfa duplicate-results view binding correction (2026-12-27)

The duplicate-results sheet now instantiates the extracted `DuplicateGroupsList(groups:)` view directly. This corrects the stale helper-style call left behind by the SwiftUI type-check decomposition. The latest CI run passed lint and reached compilation, then stopped on this unresolved symbol; the next macOS run must verify compilation and tests.

## alfa Swift 6 test-target correction (2026-12-27)

macOS CI run #189 passed strict SwiftLint across 197 files and reached Xcode test-target compilation. It then reported two mutating-URL test errors in `FinderTagServiceTests` and one Swift 6 concurrently-captured mutable-variable error in `FolderSizeServiceTests`. The follow-up source change makes the affected URLs mutable and records progress through a lock-protected Sendable test helper. The next complete macOS CI run must confirm compilation and execute the unit/UI suite; no passing result is inferred from this source correction.


## Branch 1000 implementation pass (2026-12-27)

The current branch 1000 pass adds an identity-indexed directory presentation store, byte estimates and throughput/ETA in operation progress, a bounded local operation history, reusable conflict planning, saved Smart Folder definitions, ranked collected search results, multi-root folder comparison and copy-only synchronization plans, explicit duplicate-cleanup planning, shared Git status request coalescing, per-folder view profiles, conservative remote-provider capability flags, storage analytics and a Workspace Tools dashboard exposed from the Options panel.

The same pass raises the deployment target and generated `LSMinimumSystemVersion` to macOS 27.0, moves normal and release CI to the Xcode 27 runner, and enables push/pull-request CI for branch `1000`. Source commits are present on branch 1000; do not mark the pass verified until the Xcode 27 runner has completed the full build, lint, unit and UI test job. A macOS 27 / Xcode 27 performance run remains opt-in. Dual-pane navigation, indexed directory presentation, filesystem-change coordination, byte-estimated operation progress, Smart Folders, ranked/faceted search, folder comparison, duplicate-cleanup review, storage analytics, per-folder profiles and read-only SFTP browsing are now implemented in source on branch 1000 but remain subject to automated and manual verification. Remaining engineering items are durable descriptors for additional transactional operations (especially replacement, recursive merge, Trash and metadata/comment composites), plus full content-view virtualization. The current application-wide queue and native UndoManager stack remain in-memory; the durable sidecar restores only allow-listed rename, move and copy inverses and bookmarks. Only pending items in simple keep-both copy jobs can resume after relaunch; an item that was in flight, changed or could have been published ambiguously requires explicit review. Remote SFTP mutations/download transport remain deliberately deferred. VoiceOver, Increase Contrast, Reduce Motion, keyboard-only, live SFTP, real-volume watcher behavior and 10k/50k performance remain environment-dependent acceptance gates.


## Application-wide operations follow-through (2026-12-28)

The P0 operations pass on branch `1000` advances the M4 implementation in source:

- **Shared execution:** `FileOperationCenter.shared` serializes batches across browser windows. The operation banner in each window observes the same job and queue.
- **Byte accounting:** duplicate/copy and cross-volume move paths pass native `copyfile` status callbacks into the queue. Positive byte deltas are coalesced before UI/history updates and the final partial delta is flushed after the copy call. The progress bar switches to bytes when a byte total is known and finishes at 100% on completed jobs.
- **Cross-window undo:** all browser window roots inject one application-wide `UndoManager`. The undo stack remains in memory and is not restored after relaunch.
- **Conflict review:** copy/move now use a review sheet with per-conflict Keep both, Skip, Replace and eligible folder Merge decisions. Replacement checks the reviewed source/destination identity and full snapshot again at execution; the displaced destination is preserved in the macOS Bin. Nested collisions during merge keep both.
- **Retry:** the shared center retains only failed items from byte-instrumented transfers and exposes a Retry action. Retry is limited to the current process and does not restore an arbitrary operation closure after relaunch.
- **Recovery history:** progress history is private and bounded, stores categorical operation labels rather than paths or item/destination names, prevents progress counters moving backwards, and marks active records Interrupted on next launch. This is crash detection/history reconciliation, not automatic continuation.

Automated regression tests were added for shared queue identity, live byte deltas, safe native copy accounting, retry-only-failed-items behavior, replacement undo/redo, stale conflict rejection, folder-color restoration and interrupted-history reconciliation. Their execution remains pending a completed macOS 27 / Xcode 27 workflow. The performance workflow is opt-in; manual VoiceOver, keyboard-only, real-volume cross-window/undo/collision tests, SFTP and 10k/50k benchmarks are still outstanding.


## Restart-aware operations and durable Undo/Redo (2026-12-28)

Branch `1000` adds an allow-listed durable operation sidecar:

- Simple keep-both copy batches persist source and destination bookmarks plus device/inode/birth/modification/change-time/size identities. Each item is checkpointed before execution and after success.
- Relaunch reconciliation preserves pending items, while an item that was in progress or whose outcome cannot be proven becomes Needs review. The recovery sheet resumes only pending items after bookmark resolution and identity validation; items are checked again after the copy.
- Generic automatic retry is disabled for filesystem transfer paths where an error might occur after publication.
- Durable Undo/Redo descriptors cover rename, move and copy. Item and parent-folder identities are checked before mutation; descriptor and direction updates are performed before the native UndoManager callback returns. Tools → Operation Recovery reopens the persisted journal.
- Replacement, recursive folder merge, Trash, and folder-comment/color composites are not represented as restart-safe descriptors unless every component has a supported inverse. They remain native-session operations.

The current queue and native UndoManager stack remain process-local. The durable sidecar restores only supported inverse descriptors, not arbitrary closures or the full undo stack. CI and manual macOS verification remain required; source implementation is not equivalent to a passing test run.


## P0 recovery and transaction hardening (2026-12-28)

The follow-through after the first restart-aware journal pass closes several safety gaps in source:

- **Journal preservation:** durable operations now use strict loading. A corrupt journal is backed up and surfaced as an error; a newer-schema journal is left untouched. Recovery does not silently substitute an empty state that could overwrite existing undo/job data.
- **Undo transaction boundary:** persistent undo writes an `applying` intent before changing the filesystem. The inverse descriptor and direction are committed only after the mutation succeeds. If the process exits or an operation fails between those phases, the record becomes `Needs review` and cannot be replayed automatically. Native in-session undo follows the same sequence when its descriptor was durably registered.
- **Launch reconciliation:** interrupted jobs/undo records are reconciled once per process launch, not once per window. Opening a second browser window cannot misclassify a live undo as a crash-interrupted action.
- **Directory identity:** parent/destination checks now compare stable container identity (device, inode and birth time) separately from mutable directory size/mtime/ctime. Legitimate child changes no longer invalidate a multi-item transaction, while replacing the parent directory still fails closed.
- **Source-tree recovery:** copy jobs persist a metadata fingerprint for the source tree and revalidate it before and after resume. A nested child edit is detected even when the root directory identity remains stable.
- **History retention:** active/pending copy jobs are never silently evicted to enforce the completed-history limit. Terminal records are pruned first; the store may temporarily exceed its nominal cap when all retained records still represent recoverable work.
- **Trash and replacement:** simple Bin operations and supported file replacements now have durable descriptors. Grouped undo applies inverse actions in reverse order so replacement restores and re-publishes the correct object sequence. Interrupted/review-only records can be dismissed from the recovery sheet after manual inspection.

Regression coverage has been added for corrupt-journal preservation, interrupted undo intent, launch reconciliation across windows, nested source-tree changes, active-job retention, Trash undo/redo and replacement undo/redo. These are tests added to source; they are not claimed as passing until the macOS 27 / Xcode 27 workflow completes.

Still outstanding: full queue/closure restoration across relaunch; durable recursive folder merge and comment/color composites; crash-injection and multi-process acceptance on a real macOS volume; VoiceOver and keyboard-only review; live SFTP acceptance; and 10k/50k performance evidence. The queue and native UndoManager stack remain process-local.


## Additional P0 transaction and recovery closure (2026-12-28)

- Cross-volume move undo/redo now has a persistent two-sided descriptor: it safely removes the published destination copy and restores the original Bin item, then reverses that sequence for redo.
- New file/folder/duplicate/archive outputs use a reusable created-item descriptor where an exact subtree snapshot and bookmark can be captured. Move and copy inverses also verify the bookmarked object remains in the expected parent directory.
- Review records carry a categorical, persistent reason and the item display name. The Recovery sheet identifies each unresolved item and offers Finder reveal for source and destination. Resume remains available only for separate untouched pending items.
- Durable journal access is serialized across actor reentrancy and independent windows. Every mutating method rolls back its in-memory snapshot if persistence fails. History pruning evicts ready undo entries first and never drops an applying or Needs review transaction to enforce the normal cap.
- Durable operation-journal writes use atomic JSON replacement, owner-private permissions, file synchronization, a best-effort macOS F_FULLFSYNC media flush, and directory synchronization before a save is reported successful; ordinary app stores retain standard atomic-write semantics.

The latest added tests cover cross-volume descriptor round trips, create/move/copy relocation safety, item review reason persistence, active-job retention, undo review-entry retention, and rollback of failed journal writes. These are source-level tests only; macOS CI remains the necessary compiler/test signal.


## 2026-12-28 — Personal workflow redesign (branch 1000)

Source implementation now includes configurable inline/independent Git diff presentation with a side-by-side window layout; a card-based tab manager with close/reorder/reopen/detach workflows; a standalone Search interface with List/Grid result modes, sorting, selection actions and grouped context menus; reorganized file/folder context menus; consistently styled Options and View Options panels with close buttons; and a standalone Pin Me browser workspace with overview statistics, whole-Mac lexical search and Open in Rama.

This work has source-level regression tests for the preference/window models. The changes are not verified until the macOS 27 / Xcode 27 workflow completes. Manual acceptance must cover tab lifecycle actions, both diff layouts, inline and window presentation, large and empty searches, grid selection/keyboard behavior, context-menu operation routing, multiple Pin Me windows, sandbox/bookmark access, folder drill-in and opening the current folder in a regular Rama window.
