# Stage 2 — Delivery record and remaining roadmap

Stage 2 has been implemented on further_development. The items below separate source-level completion from verification and identify the work still outside the current implementation.

## Delivered in Stage 2

- Git Core integration: re-enabled the existing Git service and panel; wired active-tab status, Git-aware sorting, folder/settings refresh, a configurable executable override, stage/unstage/commit, fast-forward-only pull and push. The embedded terminal remains intentionally excluded.
- Undo/Redo: file operations now return reciprocal identity-checked inverses; native UndoManager registration waits for the file mutation and registers the opposite action before its synchronous callback returns. Grouped file/comment renames, batch rename, Trash, copy, move, create, duplicate and archive commands have regression coverage.
- Folder comment identity: comments are keyed by device/inode/birth time; same-volume folder rename/move preserves the key, legacy path-keyed records migrate on first read, and cross-volume folder transfers relocate the private record with the transfer's undo/redo.
- Tabs and sessions: schema v6 originally recorded full recently-closed tab snapshots, including navigation state, view/sort/filter, selection and scroll anchor. Branch 1000 advances this to schema v7, adds a persisted secondary-pane snapshot and active-pane selection, and retains tab reorder/reopen behavior.
- Gallery: implemented as a fourth view with a selected-item preview, metadata, lazy filmstrip thumbnails, Quick Look, keyboard stepping, context actions and folder drop support. It is available in menus/settings and on Command-4.
- Batch and directory behavior: partial clipboard moves preserve failed items for retry; successful subsets are refreshed and recorded. Directory listing uses a cancellable lazy enumerator and no longer retains a second full URL array. Git status refresh now follows filesystem changes and executable setting changes.
- Progressive browsing: direct-folder enumeration emits bounded batches from a cancellable lazy enumerator. The awaited main-actor callback applies back-pressure; the active tab publishes an initial page and coalesced follow-up snapshots while enumeration continues. The final FileItem and sorted presentation snapshots remain complete arrays.
- Adaptive filesystem observation: fingerprint polling uses a 2-second/2,000-entry policy for local volumes, 5 seconds/500 entries for removable volumes, and 10 seconds/250 entries for network volumes to limit repeated metadata traffic on slower storage.

## Remaining engineering work

### P0 — Verification and recovery polish

1. **CI verification remains open.** Run #93 on commit 671eb911 stopped at strict SwiftLint with 35 findings before compilation/tests. Commit 4856983c addresses those findings; the macOS 26 workflow was queued as run #94. The latest follow-up commit must also pass its complete build, unit and UI suite before this gate is closed.
2. Manually verify actual Git workflows against a disposable remote and a repository with staged, unstaged, untracked, renamed and conflicted files.
3. Exercise Undo/Redo across multiple windows, failed restores, name collisions, cross-volume moves, and grouped batch renames with an interactive app window.
4. **Recovery UI automation authored.** The corrupt/future-session UI test verifies the notice, Save Recovery Copy action, original fixture bytes and exported bytes. A recovery import/restore flow remains intentionally excluded until explicit replacement confirmation and rollback semantics are designed.
5. **Tab UI automation authored.** Tests cover reorder without selection change, Control-Tab/Control-Shift-Tab cycling, reopen-closed, relaunch restoration, and persisted order/selection. The macOS UI test run must pass before this gate is verified. Git-panel smoke coverage is also authored. Smart Folders were absent from the original Stage 2 delivery and were added later on branch 1000 as multi-root, refresh-on-open saved search definitions.

### P1 — Scale and observation

1. Incremental presentation model: branch 1000 adds a stable URL-indexed directory presentation store with extension/tag/folder indexes and upserted batch merges. The browser still materializes complete item snapshots and does not fully virtualize every content view; large-folder memory remains proportional to the item count.
2. Adaptive filesystem observation: branch 1000 consolidates debounced watcher events, adaptive fingerprint polling and app-originated change notifications through a shared coordinator. Comparison with FSEvents and tuning on real APFS, removable and network volumes remain manual.
3. Byte-level operation progress: branch 1000 uses native macOS `copyfile` write callbacks for live byte deltas on duplicate/copy/cross-volume move, with coalesced UI/history updates, a final byte flush, throughput/ETA and a bounded private history. This is a real write-confirmed progress path, not a mid-file resume checkpoint; cancellation and pause remain at safe item boundaries.
4. Search: branch 1000 adds explainable filename relevance ranking, Type/Folder/Modified/Tag facets and multi-root Smart Folders. Advanced saved include/exclude policies and end-to-end ranking across every search provider remain possible future refinements.

### P2 — Optional integrations and distribution

- The embedded terminal remains a deliberate Core exclusion. Reintroduce only as an optional Developer Edition PTY with process lifecycle, environment handling, permission prompts and session recovery.
- Duplicate detection/content hashing and Finder tag actions were subsequently implemented in the base application and branch 1000 cleanup workspace. Configurable columns remain a potential future refinement after metadata costs are measured.
- The current product is personal-use, ad-hoc signed, unsandboxed and not notarized. A public release requires one coherent Developer ID/hardened-runtime/notarization/sandbox/security-scoped-bookmark design; do not enable the sandbox without redesigning unrestricted filesystem and Quick Action access.

## Exit criteria

Do not call the app production-verified until CI passes on macOS 27 / Xcode 27, the manual Git/file-operation/VoiceOver/keyboard-only acceptance sweeps are recorded, 10k/50k performance results are retained, and the intended distribution/signing model is validated.


## alfa handoff execution record (2026-12-26)

The source implementation and regression tests for the handoff's code-backed work are included in the alfa master pass. See PROJECT_STATUS.md for the 20-item status matrix. The exact macOS 26 CI result, Instruments traces, target-volume watcher comparison, VoiceOver review and live SFTP compatibility checks are verification gates, not source-edit tasks and remain pending an appropriate Mac/session. Unmeasured enumeration/snapshot/watcher redesigns were deliberately not made.


## Branch 1000 follow-through (2026-12-28)

Branch 1000 adds dual-pane navigation and session persistence, indexed directory presentation with direct append-only batch publication, filesystem-change coordination, byte-estimated operation progress/history, saved multi-root Smart Folders with a root-picker UI, ranked/faceted search, multi-root folder comparison with copy-only synchronization and fail-closed SHA-256 verification, explicit duplicate-cleanup review bound to scan-time filesystem identity, per-folder view profiles, Git status request coalescing, storage analytics, a Workspace Tools dashboard and read-only OpenSSH SFTP browsing. These features are implemented in source but are not considered verified until the current macOS 27 / Xcode 27 CI completes and their acceptance checks are exercised. Remote writes and transfer transport remain deliberately outside the read-only SFTP scope.


## P0 application-wide operations follow-through (2026-12-28)

Branch `1000` now contains source implementation for an application-wide FIFO job queue, native write-confirmed byte progress for staged transfers, one shared in-memory UndoManager across browser windows, reviewed copy/move conflicts, Bin-preserving replacement undo/redo, compatible folder merge, retry of failed transfer items and launch-time interrupted-history reconciliation.

The distinction between current-session coordination and restart durability is intentional. The queue and native UndoManager stack remain in memory; the typed recovery sidecar persists only allow-listed work and inverse descriptors. It can resume untouched pending items from eligible simple copy batches and replay supported inverses after explicit user action, but it does not reconstruct arbitrary closures or the full queue.

Do not close the verification gate until the macOS 27 / Xcode 27 workflow completes successfully and interactive checks cover cross-window execution/undo, byte progress, retries, conflict choices, replacement races, real-volume moves, VoiceOver, keyboard-only operation and performance at 10k/50k items.


## Restart-aware operations follow-through (2026-12-28)

Branch `1000` now contains the following restart-aware protections in source:

- A typed, allow-listed journal stores source/destination bookmarks, source-tree metadata fingerprints and filesystem identities for eligible simple keep-both copy batches. Only untouched pending items can resume; an item that was in flight, changed, lost access or has an ambiguous publish result becomes Needs review. The Recovery UI identifies the exact item, explains its review reason and can reveal source/destination in Finder.
- Persistent inverse descriptors cover rename, same/cross-volume move, copy, duplicate, compress/archive output, create, Trash and supported file replacement. Replacement and cross-volume moves are two-sided grouped transactions; runtime and persisted grouped inverses execute in reverse order.
- Persistent Undo/Redo saves an `applying` intent before filesystem mutation. Its new inverse and direction are saved only after success. An interrupted or failed transition becomes review-only rather than being applied twice.
- Parent-folder verification uses stable object identity, not mutable directory timestamps/size. Move/copy undo checks that the object remains under the expected parent. Copy recovery additionally checks a full source-tree metadata fingerprint before and after work.
- Corrupt or newer-schema durable journals fail closed and are not overwritten with empty defaults. Active/pending copy jobs and unresolved undo entries are not evicted to satisfy normal history caps.
- Journal reads/writes are serialized across reentrant actor awaits and independent windows. Failed disk writes restore the prior in-memory snapshot. Durable journal saves atomically replace the file, attempt macOS `F_FULLFSYNC`, and sync the directory entry before reporting success; ordinary preference/history stores retain standard atomic-write behavior.
- Launch reconciliation is guarded once per process, so opening another window cannot mark live operations interrupted. Review-only records can be dismissed after manual inspection.

The app-wide FIFO queue and native UndoManager stack remain session-local. Recursive folder merge is represented by independent child-copy items and uses item-level journal recovery/undo where eligible; a single atomic merge inverse is not implemented. Operations containing non-serializable folder-comment/color composites remain session-only. The current macOS CI run and manual crash-injection, real-volume, VoiceOver, keyboard-only, SFTP and 10k/50k performance acceptance are still required; source tests have not been counted as passing results.
