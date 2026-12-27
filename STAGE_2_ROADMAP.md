# Stage 2 — Delivery record and remaining roadmap

Stage 2 has been implemented on further_development. The items below separate source-level completion from verification and identify the work still outside the current implementation.

## Delivered in Stage 2

- Git Core integration: re-enabled the existing Git service and panel; wired active-tab status, Git-aware sorting, folder/settings refresh, a configurable executable override, stage/unstage/commit, fast-forward-only pull and push. The embedded terminal remains intentionally excluded.
- Undo/Redo: file operations now return reciprocal identity-checked inverses; native UndoManager registration waits for the file mutation and registers the opposite action before its synchronous callback returns. Grouped file/comment renames, batch rename, Trash, copy, move, create, duplicate and archive commands have regression coverage.
- Folder comment identity: comments are keyed by device/inode/birth time; same-volume folder rename/move preserves the key, legacy path-keyed records migrate on first read, and cross-volume folder transfers relocate the private record with the transfer's undo/redo.
- Tabs and sessions: schema v6 records full recently-closed tab snapshots, including navigation state, view/sort/filter, selection and scroll anchor. Tabs can be reordered from their context menu, and closed tabs can be reopened from the strip.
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
5. **Tab UI automation authored.** Tests cover reorder without selection change, Control-Tab/Control-Shift-Tab cycling, reopen-closed, relaunch restoration, and persisted order/selection. The macOS UI test run must pass before this gate is verified. Git-panel smoke coverage is also authored. Smart Folders are intentionally excluded as extra sophistication.

### P1 — Scale and observation

1. Incremental presentation model: batch enumeration now uses an awaited main-actor callback for back-pressure and coalesces UI snapshots; each published snapshot is still sorted/filtered as a whole. A future indexed presentation store should incrementally merge sort/filter results and virtualize all content views for very large directories.
2. Adaptive filesystem observation: consolidate watcher notifications, polling fallback and app-originated operation notifications; tune polling for removable/network volumes and very large directories.
3. Byte-level operation progress: add progress for large copies/archives and safe cancellation/cleanup checkpoints without interrupting atomic rename/rollback steps.
4. Search: optional bounded local content search is implemented for allow-listed UTF-8 text files up to 2 MiB; whole-Mac content search uses Spotlight's existing text index. Filename matching remains the fast/default mode. Include/exclude rules and relevance ranking remain future refinements.

### P2 — Optional integrations and distribution

- The embedded terminal remains a deliberate Core exclusion. Reintroduce only as an optional Developer Edition PTY with process lifecycle, environment handling, permission prompts and session recovery.
- Add optional duplicate detection/content hashing, Finder tag support and configurable columns only after their metadata costs are measured.
- The current product is personal-use, ad-hoc signed, unsandboxed and not notarized. A public release requires one coherent Developer ID/hardened-runtime/notarization/sandbox/security-scoped-bookmark design; do not enable the sandbox without redesigning unrestricted filesystem and Quick Action access.

## Exit criteria

Do not call the app production-verified until CI passes on macOS 27 / Xcode 27, the manual Git/file-operation/VoiceOver/keyboard-only acceptance sweeps are recorded, 10k/50k performance results are retained, and the intended distribution/signing model is validated.


## alfa handoff execution record (2026-12-26)

The source implementation and regression tests for the handoff's code-backed work are included in the alfa master pass. See PROJECT_STATUS.md for the 20-item status matrix. The exact macOS 26 CI result, Instruments traces, target-volume watcher comparison, VoiceOver review and live SFTP compatibility checks are verification gates, not source-edit tasks and remain pending an appropriate Mac/session. Unmeasured enumeration/snapshot/watcher redesigns were deliberately not made.
