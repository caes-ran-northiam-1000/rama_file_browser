# Testing and acceptance

Do not mark a milestone complete from source inspection alone. Record the actual macOS version and hardware for each manual pass. The app's minimum deployment target is macOS 26.0.

## Local verification commands

```sh
xcodegen generate
swiftlint lint --strict
./scripts/ci.sh
```

The CI script regenerates the project, runs strict SwiftLint, then runs the `RBWM` scheme's unit and UI test targets. Run it on macOS 26.0+ with Xcode, XcodeGen and SwiftLint installed.

## Test pass log

| Date | macOS | Mac model | Build / revision | Result | Notes |
|---|---|---|---|---|---|
| | | | | | |

## M0 — Project setup

- [ ] XcodeGen generates the project without warnings.
- [ ] SwiftLint strict passes.
- [ ] Build succeeds with RBWM target warnings treated as errors.
- [ ] Unit and UI test targets launch and complete.
- [ ] App launches and displays `Rama File Browser`.
- [ ] App icon appears in Finder, Dock and app switcher.
- [ ] `LSMinimumSystemVersion` is 26.0 and the app launches on macOS 26.0.

## M1 — Window and browsing

- [ ] Home, Desktop, Documents, Downloads and mounted volumes browse correctly.
- [ ] Back, Forward, Up, Home, Open and Recents navigation behave correctly.
- [ ] Sidebar collapse and pane resizing preserve usable content width.
- [ ] Permission/unreadable and missing-folder states explain the problem.
- [ ] External Finder changes refresh the active directory without manual reload.
- [ ] VoiceOver identifies toolbar, tabs, sidebar rows, cards and selection state.

## M2 — Visual quality

- [ ] Grid folder/file sections, card sizes and corner radii match design reference.
- [ ] Light, Dark, Increase Contrast and Reduce Motion are checked.
- [ ] Text Size Small/Medium/Large updates cards, list, columns, tabs and sidebar.
- [ ] Selection contrast and long-name truncation remain legible.

## M3 — Tabs

- [ ] Each tab has independent location, history, selection, filters, sort and view mode.
- [ ] New, close, switch and reopen-closed-tab flows work.
- [ ] Session state survives relaunch and malformed stored state falls back safely.

## M4 — File operations

- [ ] Create, rename, duplicate, copy, move and Bin actions work.
- [ ] Name collisions never overwrite existing data.
- [ ] Same-volume and cross-volume transfer behavior is verified with real volumes.
- [ ] Undo restores operations or explains when a restore path is blocked by a collision.
- [ ] No permanent-delete path exists in the browser.

## M5 — Terminal

- [x] Terminal integration is intentionally disabled in Core and excluded from the active build.
- [ ] Re-enable only as part of the Developer Edition.
- [ ] `vim`, `top`, colors, alternate screen, resize and Ctrl-C work.
- [ ] Closing the drawer terminates its shell process.
- [ ] Navigation does not type into an already running foreground application.

## M6 — Git

- [x] Git integration is intentionally disabled in Core; no startup scans or automatic status polling.
- [ ] Re-enable only as part of the Developer Edition.
- [ ] Branch, upstream, ahead/behind, clean, changes and conflict states match Git CLI.
- [ ] Porcelain parsing covers modified, staged, untracked, renamed and conflicted paths.
- [ ] Stage, Unstage, Commit, Pull --ff-only and Push are tested in a disposable local remote.
- [ ] Discard tracked changes is confirmed and preserves staged state.
- [ ] Untracked discard moves to the Bin; `git clean` is never invoked.

## M7 — Comments

- [ ] Adding the first comment creates `.rbwm-comments`; viewing an empty panel does not.
- [ ] Replies display in a single level and oldest-first order.
- [ ] Only the current author can edit/delete their top-level comments and replies.
- [ ] Rename migrates comments and Cmd-Z migrates them back.
- [ ] Corrupt comments are not overwritten; Reveal in Finder is available.

## M8 — Menus and shortcuts

- [ ] Menu commands open folders, create/close/reopen tabs and toggle panels.
- [ ] `ShortcutRegistryTests` reports no duplicate key combinations.
- [ ] Context menus expose applicable actions and disable/reject invalid actions.
- [ ] Finder's Open Files in RBWM Service and URL-opening route work.

## M9 — Alternate views and sorting

- [ ] Grid, List, Columns and Gallery work with mouse and keyboard.
- [ ] Sorting works for name, date, size, kind and tags. Git status sort is hidden while Git is disabled.
- [ ] Folders remain before files in ascending and descending order.
- [ ] Selection and sort state survive tab switches and relaunch.

## M10 — Search, filters and collections

- [ ] Current-folder and recursive search return the expected local results.
- [ ] Hidden files follow the Show Hidden preference in browse and search.
- [ ] Spotlight name and natural-language search are verified on macOS 26.
- [ ] Type/date/size/tag/comment filters combine as AND. Saved Git filters are ignored while Git is disabled.
- [ ] Starred, Pinned and Recents survive relaunch; stale bookmarks are pruned.

## M11 — Quick Actions and Settings

- [ ] General, Appearance, Comments and Quick Actions settings persist; terminal/Git settings are hidden.
- [ ] Changes to hidden files, text size, card size and corners apply to open windows.
- [ ] Custom actions receive selected paths through the newline-delimited and JSON environment variables.
- [ ] Run only trusted custom commands and verify output/error handling.

## M12 — System integration and release

- [ ] Open Files in RBWM Finder Service works for files and folders.
- [ ] App can be opened via file URL and app launch.
- [ ] Personal-use local signing and disabled sandbox are understood and accepted.
- [ ] VoiceOver, accessibility, performance and visual sweeps are recorded.
- [ ] Distribution decision is revisited before sharing outside the owner's Mac.

## Performance pass

- [ ] Generate fixtures with `scripts/make_perf_fixtures.sh`.
- [ ] Measure 10,000 and 50,000 item browsing/search responsiveness.
- [ ] Confirm directory watcher does not create a reload storm on large copy operations.
- [ ] Observe memory usage with thumbnails and Gallery view.
