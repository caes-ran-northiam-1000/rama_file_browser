
# Changes: hardening pass

## 2026-12-28 — Drag/drop, search modes and keyboard workflow

- Added a persisted Inline/External Search Mode setting. Toolbar, Options-panel and Command–F entry points use the same router; Inline reuses cancellable streaming SearchModel/SearchService with an in-pane query field, current-folder/recursive/global scope, focus, Escape, loading/error states and result keyboard navigation.
- Added a shared destination-aware drop modifier with self/descendant validation, move/copy affordance, invalid-drop feedback and per-folder destinations across browser and search surfaces. Favorites accept folders only; custom favorites keep their existing reorder behavior and duplicate pins remain no-ops.
- Added count-aware drag previews, Option-drag copy and same-folder non-destructive duplication. Existing collision review, no-replace publication and cross-volume verification remain the filesystem execution path.
- Added AppKit multi-item drag-out using one NSDraggingItem per selected URL. External drags are copy-only and use an explicit handle to preserve the existing SwiftUI in-app multi-selection gesture.
- Added cut-state tracking with pasteboard-generation validation and dimmed source items, plus stale-state recovery when clipboard restoration fails.
- Corrected Cmd+O to open the selection, moved the folder picker to Cmd+Option+O, added text-field/modal focus scoping and keyboard selection navigation across Grid, Columns, Gallery and Search.
- Registered Favorite and pinned-item changes with the native UndoManager using state checks; filesystem operations continue to use the existing identity-checked durable undo journal.
- Added regression tests for Search Mode settings persistence and cut-clipboard generation/path tracking. Native macOS drag sessions and filesystem UI gestures still require a hands-on macOS 27 pass.

## 2026-12-27 — Duplicate-results view binding
