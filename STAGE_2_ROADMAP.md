# Stage 2 — Product completion roadmap

Stage 2 is intentionally not implemented in the Stage 1 commit. This file records the next development sequence for review before work begins.

## P0 — Data integrity and interaction completeness

1. **Asynchronous undo/redo correctness.** Replace the current one-way asynchronous UndoManager bridge with an explicit reversible operation model. Make undo/redo serialization, failure rollback, grouped multi-item actions and per-window ownership testable; never report an undo as complete while its filesystem mutation is still pending.
2. **Stable folder identity for comments.** Move comments from canonical-path-only keys to stable folder identity (with path aliases/migration), so renaming or moving a containing folder does not orphan its notes. Preserve a recoverable migration path for existing Application Support and legacy .rbwm-comments records.
3. **Complete tab/session restoration.** Persist the full TabSnapshot for recently closed tabs (navigation stacks, filters, selection and scroll anchor), add tab reordering and next/previous tab shortcuts, and handle corrupt/future session schemas with a visible recovery notice.
4. **File-operation transaction reporting.** Give copy/move/rename/archive operations explicit per-item outcomes, recovery actions and durable logs. Strengthen cross-volume verification beyond size/entry counts where a correctness-sensitive mode is selected.

## P1 — Responsiveness at real-world scale

1. **Incremental directory model.** Replace full-directory materialization with a cancellable enumerator feeding bounded batches. Preserve folder-first ordering and selection by stable URL identity while supporting progressive sorting/filtering.
2. **Virtualized list/grid and thumbnails.** Ensure only visible and near-visible rows/cards request thumbnails; use priority-aware prefetch, cache invalidation on file changes, and memory/latency instrumentation.
3. **Adaptive filesystem observation.** Consolidate watcher notifications, polling fallback and app-originated operation notifications into one coalesced refresh pipeline. Avoid repeated full rescans on network, removable and very large volumes.
4. **Operation-level progress and cancellation.** Add byte-level progress for large copies/archives, cancellation inside long-running work where safe, and resumable/cleanup states for interrupted operations.

## P1 — Search and discovery

1. **Richer search semantics.** Add optional content search, explicit result ranking, exclusion/include scopes, and clear indication of Spotlight availability versus a successful zero-result search.
2. **Unified saved-search model.** Make filters, scope, hidden-file settings and location/bookmark state fully reproducible from Smart Folders and search windows.
3. **Navigation quality.** Add reliable Go to Folder validation on network and security-scoped paths, tab history restoration, and clear treatment for stale bookmarks and offline volumes.

## P2 — File management and professional workflows

- Complete Gallery/preview mode with Quick Look-backed media navigation and clear package handling.
- Add configurable columns, metadata sorting, file tags/labels where supported, duplicate detection and optional content hashing.
- Improve batch rename with live preview, collision resolution, undo/redo and dry-run export.
- Add copy/move conflict resolution choices (skip, replace with backup, keep both, compare) while retaining no-silent-overwrite defaults.
- Add workspace presets (saved tab sets, sidebar visibility, view/sort/filter preferences) and optional per-folder presentation settings.

## P2 — Optional Developer Edition

- Re-enable Git only behind an explicit feature capability, with repository discovery, status refresh, stage/unstage/commit, fast-forward-only pull, push, conflict visibility and destructive-action safeguards.
- Reintroduce an embedded terminal only as an opt-in integration with process lifecycle control, environment handling and clear permission boundaries. Keep the existing external Terminal launcher as the safe Core default.
- Keep optional integrations isolated from file browsing so a broken integration cannot degrade core directory listing.

## P0 before any general distribution

- Decide whether the product remains personal-use or becomes distributable.
- For distribution, design Developer ID signing, hardened runtime, notarization, sandbox/security-scoped bookmark access and entitlement/privacy policy as one coherent change; do not simply switch sandboxing on while custom shell actions and unrestricted file access remain enabled.
- Run VoiceOver, keyboard-only, Increase Contrast and Reduce Motion acceptance passes on supported macOS versions.
- Establish reproducible reference-machine performance budgets and maintain xcresult artifacts for release candidates.

## Stage 2 exit criteria

Stage 2 should not be called complete until the P0 items have end-to-end tests, P1 performance has measured before/after results on 10k/50k and larger real folders, UI workflows are accessibility-verified, and the chosen distribution target has a signed release path.
