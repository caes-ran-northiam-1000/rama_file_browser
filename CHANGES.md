# Changes: hardening pass

Twenty changes across data safety, file operations, UI responsiveness, search, code health, and build.

## Data integrity
1. **Backups never overwrite the last good copy.** Corrupt loads write a timestamped `.bak`, and the three newest are kept (`PersistenceStore`).
2. **Newer-version files are never overwritten.** `save` refuses with `blockedByNewerVersion`, so a downgrade cannot destroy data (`PersistenceStore`).
3. **Comment ownership uses a per-install ID.** Login names are display names only (`CommentIdentity`, `CommentsStore`).
4. **Comments leave browsed folders.** They live in a private store keyed by canonical folder path. Legacy `.rbwm-comments` files are read once, copied on the next write, and never deleted.

## File operations
6. **No-replace renames.** `renamex_np(RENAME_EXCL)` makes the check and move atomic on one volume (`FileOperations.moveWithoutReplacing`).
7. **Verified cross-volume moves.** The copy's entry count and byte total must match the source before the original is trashed. A mismatch removes the copy and keeps the original (`verifyCopy`).
8. **Undo checks identity.** Undo of create, duplicate, compress, copy, and move trashes an item only if its device, inode, and birth time still match (`trashIfUnchanged`).

## UI and responsiveness
9. **Address bar check is off the main actor.** The existence check runs in a detached task (`BrowserToolbar`).
10. **Opened URLs are classified off the main actor** (`MainView+Lifecycle.handleOpenURLs`).
11. **Sidebar display names are computed once** when volumes and favorites load (`SidebarView`).
14. **Visible entries are re-checked every two seconds** for in-place edits the directory watch cannot see. Folders over 2,000 entries are skipped (`DirectoryFingerprint`, `startDirectoryPolling`).

## Search
12. **Tag search is bounded** by the same limit the streaming search uses.
13. **Heavy folders are skipped in recursive search** (`.git`, `node_modules`, `.build`, `DerivedData`) unless the search term names the folder.

## Code health and tests
15. **Dead panels removed:** `GitPanel.swift` and `TerminalDrawer.swift`, along with their exclusions in `project.yml`.
16. **Failures in persistence, comments, and cleanup are logged** with `os.Logger`. Best-effort reads in search and duplicate detection stay silent by design.
17. **User-facing literals are localized,** and a SwiftLint rule blocks new bare literals in `showErrorMessage`, `statusMessage`, and `alertMessage`.
18. **Feature flags are injectable.** `FilterSetFiltering.apply` and `FilterSet.hasNoActiveFilters` take the flags as parameters, so tests check both states explicitly.

## Build and performance
19. **Pre-build lint fails when SwiftLint is missing,** matching `ci.sh`.
20. **Performance budgets fail the run.** Listing 10k and 50k items and sorting 10k items have time limits, overridable with `RBWM_PERF_MAX_*_SECONDS`. `benchmark.sh` runs this suite, so a regression fails it.

## Behavior changes to review
- **Comments on renamed or moved folders.** Comments follow the folder path, so moving or renaming a folder detaches its comments. Previously the file traveled with the folder. Plan a migration if this matters.
- **Existing comments are read-only for their original authors.** They were keyed by login name. Ownership now uses the install ID, so old comments cannot be edited or deleted. Accepting login-name ownership for legacy comments would reintroduce spoofing.
- **Comments are local to each Mac.** They no longer sync with a folder through Dropbox, iCloud, or git.
- **Files from newer builds block saves.** The app keeps loading defaults and shows the reset notice, but it will not save over the newer file until that file is removed or the app is updated.
- **Recursive search skips build and dependency folders** unless the search names them.
- **Polling cost.** Each watched folder is re-checked every two seconds. This is cheap for ordinary folders but adds metadata reads for folders near the 2,000-entry limit.

## Not verified here
This pass was edited and checked without Xcode. Every changed Swift file parses with a Swift grammar (tree-sitter), and the two errors that remain also exist in the original code. Run `scripts/ci.sh` on macOS before relying on it. The performance budgets are conservative starting values and should be calibrated on reference hardware.
