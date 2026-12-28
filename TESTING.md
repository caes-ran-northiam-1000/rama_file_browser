# Testing and acceptance

Do not mark a milestone complete from source inspection alone. Record the actual macOS version and hardware for each manual pass. The app's minimum deployment target is macOS 27.0.

## Local verification commands

~~~sh
brew install xcodegen swiftlint shellcheck
xcodegen generate
npm ci && npm run test:diff-highlighter
plutil -lint RBWM/Resources/Info.plist RBWM/Resources/RBWM.entitlements
for script in scripts/*.sh; do bash -n "$script"; done
shellcheck scripts/*.sh
swiftlint lint --strict
./scripts/ci.sh
~~~

The CI script installs the lockfile-pinned Node dependencies, builds and tests the diff highlighter, regenerates the project, runs plist validation, Bash syntax checks, ShellCheck and strict SwiftLint, then enables code coverage and runs the RBWM scheme's unit and UI test targets. Run it on macOS 27.0+ with Xcode, XcodeGen, SwiftLint, ShellCheck and Node.js 20+ installed. Set RESULT_BUNDLE to preserve the .xcresult bundle.

The GitHub Actions workflow runs on Xcode 27 on macOS 27 Apple Silicon and pins Node.js 22.20.0 through an immutable setup-node action reference. Hosted CI disables code signing for test and benchmark builds because the local development certificate is intentionally unavailable; normal local builds retain the project's manual signing identity. Performance tests are opt-in and run in a dedicated job:

~~~sh
./scripts/benchmark.sh
~~~

The benchmark script generates the 10k/50k file fixtures and stores test metrics and duration attachments in an Xcode result bundle. The suite measures directory listing, name sorting, Git-status sorting and combined filtering at 50,000 items.

## Test pass log

| Date | macOS | Mac model | Build / revision | Result | Notes |
|---|---|---|---|---|---|
| | | | | | |

## M0 — Project setup

- [ ] XcodeGen generates the project without warnings.
- [ ] SwiftLint strict passes.
- [ ] Build succeeds with RBWM target warnings treated as errors.
- [ ] Unit and UI test targets launch and complete.
- [ ] App launches and displays Rama File Browser.
- [ ] App icon appears in Finder, Dock and app switcher.
- [ ] LSMinimumSystemVersion is 27.0 and the app launches on macOS 27.0.

## M1 — Window and browsing

- [ ] Home, Desktop, Documents, Downloads and mounted volumes browse correctly.
- [ ] Large folders show an initial page while enumeration continues; cancelling navigation stops further batch publication.
- [ ] Sorting/filtering stays responsive while progressive batches are arriving; no entries are lost or duplicated between partial and final snapshots.
- [ ] Direct-child batch enumeration respects hidden-file preferences and never descends into child folders or package contents.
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

## M3 — Tabs and windows

- [ ] Each tab has independent location, history, selection, filters, sort and view mode.
- [ ] New, close, switch and reopen-closed-tab flows work.
- [ ] Control-Tab and Control-Shift-Tab cycle between tabs and wrap at both ends.
- [ ] Tab context menu reorders tabs without changing the selected tab.
- [ ] A corrupt/future schema session is copied to the recovery key before a fallback tab is saved.
- [ ] Session state survives relaunch and malformed stored state falls back safely.
- [ ] Existing v1-v5 sessions restore all tabs into the ordinary tab strip and ignore obsolete split-pane assignments.

- [ ] Save a named workspace with multiple tabs, different view/sort/filter states, and a selected tab; close/reopen the app and restore it.
- [ ] Restore a workspace with a tab ID/location matching the current window; verify the active content reloads and Recently Closed contains no duplicate tab IDs.
- [ ] Save an existing workspace name with different tabs; verify it updates the existing entry. Delete a workspace and verify deletion persists across relaunch.
- [ ] Verify the 20-workspace limit and invalid/empty names show an actionable error without corrupting existing entries.

## M4 — File operations

- [ ] Create, rename, duplicate, copy, move and Bin actions work.
- [ ] Name collisions never overwrite existing data; case-only collisions are handled correctly on case-sensitive and case-insensitive volumes.
- [ ] Simulate a publication race where a destination appears after enumeration; verify the transfer retries with a new name and preserves both the competing item and source.
- [ ] Drag, cut/paste or move selected items into their current folder; verify no `copy` rename or false Undo action is created, and mixed batches still complete remaining moves.
- [ ] Same-volume and cross-volume transfer behavior is verified with real volumes.
- [ ] A failed batch-rename finalization restores swaps/cycles without leaving temporary files.
- [ ] Undo restores operations or explains when a restore path is blocked by a collision.
- [ ] No permanent-delete path exists in the browser.
- [ ] Multi-item progress shows completed and processed counts; cancellation takes effect between filesystem items.
- [ ] An operation failure is visible and does not silently replace a running operation.

- [ ] Pause a multi-item operation and verify no next item starts until Resume; then verify completion.
- [ ] Cancel a paused operation; verify the worker wakes cleanly and completed work is retained.
- [ ] Verify the operation banner and pause/resume/cancel/dismiss controls across operation states.
- [ ] Set, toggle and clear Finder tags from context menus; verify tags persist in Finder, the affected browser tab refreshes immediately, and Activity History records the change.
- [ ] With multiple selected files, toggle a Finder tag: it is added to all when any selected item lacks it, or removed from all when all already have it; clear tags removes all tags from the selection.
- [ ] Verify a partially failed bulk tag action reports failures while retaining successful updates and refreshing all affected folders.
- [ ] Filter by multiple Finder tags; verify any selected tag matches, while tag filtering combines with type/date/size/Git/comment filters using AND.
- [ ] Open a supported file with an alternate installed application; verify it receives the original file URL.
- [ ] Search Settings → Shortcuts by action name, displayed key and normalized key combination; verify empty results are explained.

- [ ] Verify Copy/Cut/Duplicate/Bin/Rename/Open Selected/Quick Look/Print are disabled without the required selection; Rename and Show Original require exactly one selected item.
- [ ] Verify Paste and Move Clipboard Items Here are disabled outside a real folder location, and Select All is disabled for an empty listing.

## M5 — Terminal

- [x] Embedded SwiftTerm/PTY drawer is intentionally disabled in Core and excluded from the active build.
- [ ] The toolbar's “Open folder in Terminal” action launches Terminal at the selected tab's current folder.
- [ ] Verify spaces, Unicode, leading hyphens and deep folder paths on macOS.
- [ ] Re-check that the external launcher does not open a shell command or inject path text into an existing terminal session.

## M6 — Git

- [ ] Git status refreshes when the active folder/tab, folder contents or configured executable changes.
- [ ] Branch, upstream, ahead/behind, clean, staged, unstaged, untracked and conflict states match Git CLI.
- [ ] All local branches are listed; switching a branch preserves dirty work or reports Git's refusal without force.
- [ ] The Branches tab lists local and remote-tracking branches with current/upstream/ahead/behind state; expanded local cards show ahead/behind counts against every other local branch; Fetch All refreshes refs and prunes deleted remote branches.
- [ ] Changes content scrolls when it exceeds the panel height; selecting an unstaged tracked or untracked file shows a syntax-highlighted working-tree diff with distinct added/removed rows.
- [ ] History loads the latest 20 commits reachable from the current `HEAD`, and Load more appends the next 20; selecting a commit shows author metadata, message, changed-file summary and patch.
- [ ] Creating a branch from HEAD or another start point works with and without checkout; rename and upstream selection update the branch list.
- [ ] Set Upstream checks the selected remote: it uses an existing same-name branch without pushing, or creates and tracks one when absent.
- [ ] Remote checkout creates a local tracking branch, while an existing local tracking branch switches instead of attempting a duplicate.
- [ ] Delete refuses the current branch and unmerged branches; no force-delete action is exposed.
- [ ] Push, publish, and fast-forward pull target the selected branch's configured upstream and preserve Git's failure details.
- [ ] Bring can merge multiple local and remote source branches into a selected local target; remote sources are fetched first and the target remains checked out.
- [ ] Bring refuses a dirty worktree without switching or stashing; a conflict stops later merges, refreshes status, and reports any earlier merges that remain.
- [ ] Porcelain parsing covers modified, staged, untracked, renamed and conflicted paths.
- [ ] Per-file Stage/Unstage, Stage All, and Commit are tested in a disposable repository.
- [ ] Pull --ff-only, Push, and publishing a branch to a configured remote are tested with a disposable local remote.
- [ ] GitHub Device Flow requests `public_repo` and `read:user`, displays the authenticated login in Settings and the Branches tab, stores the account credential in Keychain, and can disconnect it.
- [ ] GitHub HTTPS operations use the connected Keychain credential instead of cached `github.com` helpers; unrelated HTTPS hosts retain their configured helpers.
- [ ] A connected account authenticates HTTPS remotes on `github.com` only; other hosts and SSH remotes never receive the GitHub token.
- [ ] Create a remote branch from a local branch or commit; existing remote branch names are not overwritten.
- [ ] Rename a remote branch atomically, update local tracking refs, and preserve the original remote branch if the server refuses the atomic update.
- [ ] Delete a remote branch only when its advertised revision is unchanged; remove its local remote-tracking ref after success.
- [ ] Discard tracked changes preserves staged state.
- [ ] An explicit Git executable override takes priority; invalid paths produce a clear panel error.
- [ ] Untracked discard moves to the Bin; git clean is never invoked.

## M7 — Comments

- [ ] Adding the first comment writes to the private Application Support comment store; viewing an empty panel does not create or modify data.
- [ ] Replies display in a single level and oldest-first order.
- [ ] Only the current author can edit/delete their top-level comments and replies.
- [ ] Rename and batch rename migrate comments; undo migrates them back.
- [ ] Multiple RBWM processes adding comments to the same folder do not lose updates.
- [ ] Corrupt comments are not overwritten; Reveal in Finder is available.
- [ ] Legacy in-folder .rbwm-comments data loads and is copied to the private store on the next write; the legacy file is preserved.
- [ ] Same-volume folder renames preserve comments through filesystem identity.
- [ ] Cross-volume folder transfers relocate the private comments record and Undo/Redo moves it back without overwriting another record.
- [ ] Older path-keyed Application Support records migrate on first read; legacy in-folder .rbwm-comments files remain preserved.
- [ ] Read-only folders can still be browsed with comments panel closed.

## M8 — Menus and shortcuts

- [ ] Menu commands open folders, create/close/reopen tabs and toggle panels.
- [ ] ShortcutRegistryTests reports no duplicate key combinations.
- [ ] Context menus expose applicable actions and disable/reject invalid actions.
- [ ] Finder's Open Files in RBWM Service and URL-opening route work.

## M9 — Alternate views and sorting

- [ ] Grid, List, Columns and Gallery work with mouse and keyboard; Gallery preview follows selection, metadata and Quick Look actions.
- [ ] Sorting works for name, date, size, kind and Git status when the active folder is in a repository.
- [ ] Folders remain before files in ascending and descending order.
- [ ] Selection and sort state survive tab switches and relaunch.

## M10 — Search and filters

- [ ] Current-folder and recursive filename search return expected local results.
- [ ] Optional local content search matches allow-listed UTF-8 text files up to 2 MiB, remains off by default, and skips binary/oversized files.
- [ ] Whole-Mac content search queries Spotlight's existing text index.
- [ ] Hidden files follow the Show Hidden preference in browse and search.
- [ ] Spotlight name and natural-language search are verified on macOS 27.
- [ ] Type/date/size/comment filters combine as AND. Git-specific filters and sort controls appear only when the active folder belongs to a repository.
- [ ] Recents survive relaunch; stale bookmarks are pruned.

- [ ] Search history records only completed non-empty queries, deduplicates equivalent requests, retains scope/root/content options, survives relaunch, and stays capped at 30 entries.
- [ ] Reopen a same-root history item in the current panel; reopen a different-root item in a new Search window with its original search options.
- [ ] Clear Search History from the recent-search menu and verify the cleared state propagates to other open Search panels.

## M11 — Quick Actions, Activity and Settings

- [ ] General, Appearance, Comments, Git executable path and Quick Actions settings persist; embedded terminal settings remain hidden in Core.
- [ ] Changes to hidden files, text size, card size and corners apply to open windows.
- [ ] Custom actions receive selected paths through the newline-delimited and JSON environment variables.
- [ ] Activity History opens from Quick Actions and lists newest events first.
- [ ] Activity filters by text and kind, exports filtered CSV and clears history only after confirmation.
- [ ] CSV output quotes commas/quotes/newlines and neutralizes formula-like values beginning with `=`, `+`, `-` or `@`.
- [ ] Confirm exported CSV visibly contains local paths and treat the export file as sensitive.
- [ ] Activity text/details are bounded; legacy activity JSON without location/details still decodes; history is capped at 500 entries.
- [ ] Run only trusted custom commands and verify output/error handling.

- [ ] Export Diagnostics from Settings → Info; verify the user chooses the destination and the JSON contains only app/OS/build/system metadata, feature flags and aggregate counts.
- [ ] UI automation saves and restores a named two-tab workspace after an extra tab is created.
- [ ] UI automation completes a Search-window query and finds it in Recent Searches.
- [ ] UI automation opens Settings → Info and finds the privacy-safe diagnostics export action.
- [ ] Seed activity text/location/details, search terms and workspace paths with unique private markers; verify none appear in the diagnostics JSON.
- [ ] Verify diagnostics export failure is surfaced and does not leave a partial destination file.

## M12 — System integration and release

- [ ] Open Files in RBWM Finder Service works for files and folders.
- [ ] App can be opened via file URL and app launch.
- [ ] Personal-use local signing and disabled sandbox are understood and accepted.
- [ ] The release script rejects tags that do not match MARKETING_VERSION.
- [ ] A test tag creates a draft release containing app ZIP, checksum and build metadata.
- [ ] Gatekeeper behavior for the ad-hoc signed, unnotarized archive is documented and accepted.
- [ ] Distribution decision is revisited before sharing outside the owner's Mac.

- [ ] Folder storage analysis reports top extensions and largest files; selecting a largest-file result reveals that exact file in Finder.
- [ ] Duplicate discovery groups exact content (not merely equal names/sizes), streams hashes, excludes symlinks and hard links, handles changing/unreadable files, cancels promptly and reports the 100,000-file truncation boundary.

## M13 — Advanced file management

- [ ] Metadata inspector reads size/allocated size, dates, UTI, permissions, owner/group, volume, inode/link count and symlink target where supported.
- [ ] Unsupported metadata appears as Unknown/unavailable and does not break the inspector.
- [ ] Activity History search, kind filter, export and clear behavior are verified with real events.
- [ ] A corrupt/future-session banner exports the untouched recovery JSON through Save Recovery Copy.

## M14 — Production quality

- [ ] macOS CI passes on Xcode 27 on macOS 27 Apple Silicon.
- [ ] CI runs `plutil`, Bash syntax checks, ShellCheck and strict SwiftLint before Xcode build/test.
- [ ] GitHub Actions dependencies are pinned to immutable commit SHAs.
- [ ] Xcode result bundles are uploaded for failed CI runs and performance runs.
- [ ] UI automation verifies accessibility identifiers and meaningful labels for key workflows.
- [ ] VoiceOver, Increase Contrast, Reduce Motion and keyboard-only interaction are swept manually on macOS 27.
- [ ] 10k and 50k directory-listing and sorting measurements are recorded from the performance job.
- [ ] Large copy/move operations do not trigger an excessive watcher reload storm.
- [ ] Versioned persistence, release tag validation, archive, checksum and draft release are exercised.
- [ ] README, ARCHITECTURE, DECISIONS, OPEN_QUESTIONS, PROJECT_STATUS and this checklist agree with the source.

## Performance pass

- [ ] Generate fixtures with scripts/make_perf_fixtures.sh.
- [ ] Run scripts/benchmark.sh and retain the .xcresult bundle.
- [ ] Measure 10,000 and 50,000 item enumeration and sort responsiveness.
- [ ] Measure 50,000-item Git-status sorting and combined date/size filtering.
- [ ] Confirm directory watcher does not create a reload storm on large copy operations.
- [ ] Observe memory usage with thumbnails and a 50k snapshot.
- [ ] Record Mac model, macOS build, Xcode version, runner architecture, commit and benchmark result bundle.


## alfa handoff coverage

New focused tests cover Quick Open cache freshness and ranking, folder sizes and hard links, diff size/type policies, developer search syntax, large-file seeking, ZIP adversarial inputs, Git worktrees, file history/blame, SFTP parsing and GitHub status lookups.

The branch CI now runs on pushes to `alfa`. The performance job runs three 10k/50k benchmark passes only when explicitly requested through `workflow_dispatch` with `run_performance=true`. The main macOS build/lint/unit/UI job still runs on every push to `alfa`. Result bundles and logs are uploaded as Actions artifacts.

### macOS-only verification still required

- Inspect the CI run for the exact commit and resolve any compiler, strict-concurrency, lint, unit-test or UI-test failures.
- Capture Instruments Time Profiler/Hangs traces for 50k folder opening, continuous scrolling, tab switching, rapid navigation, load cancellation and file-copy/unzip bursts.
- Measure the filesystem cache condition and memory on the target Mac. The automated three-pass benchmark does not flush caches; it must not be described as a cold-cache test.
- Compare the existing directory event/debounce/adaptive polling watcher against FSEvents on actual APFS, removable and network volumes before replacing it.
- Complete keyboard-only, VoiceOver, Increase Contrast, Reduce Motion and text-size checks from `ACCESSIBILITY_AUDIT.md`.
- Check diff-sheet sizing/scrolling on small laptop and large external displays.
- Test SFTP against live OpenSSH and non-OpenSSH servers and exercise cancellation/authentication errors.
- Reaffirm the documented personal-use, ad-hoc and unnotarized release decision before any wider distribution.

This environment did not provide macOS/Xcode, Instruments, VoiceOver or live SFTP credentials. Those verifications remain open rather than being counted as passes.


## Follow-up UI and cache regression coverage

- `testCorruptSessionRecoveryNoticeExportsUntouchedJSON` launches a future-version session fixture, verifies the recovery banner, triggers Save Recovery Copy and asserts the exported bytes and source fixture are unchanged.
- `testTabOrderAndSelectionRestoreAfterRelaunch` reorders tabs, terminates/relaunches the app under a stable test session ID, and checks order plus selected tab.
- Quick Open cache tests verify the repository-count bound, least-recently-used eviction and explicit invalidation.
- Git worktree tests verify ignored data is treated as dirty and is not removed.
- Diff boundary tests verify exactly 100,000 lines are displayable and the next line exceeds the limit.
- ZIP extraction validates the complete extracted directory/file path set, file sizes and aggregate bytes before publishing the destination.


## Branch 1000 — Workspace expansion

- [ ] Enable/disable Dual Pane; primary and secondary panes retain independent navigation, selection, sort, filters and view mode.
- [ ] Focus panes using Control-Option-1/2 and toggle with Control-Option-D; unavailable secondary-pane commands remain disabled.
- [ ] Relaunch with both panes open and verify schema-v7 restores the secondary snapshot and active pane without changing existing tab order.
- [ ] Copy/move selected local items to the opposite pane; validate folder self/descendant guards, name collisions, partial failures and refresh of both panes.
- [ ] Stream directory batches that insert, update and repeat the same URL; verify no duplicate rows, stable selection and correct extension/tag indexes after rename and refresh.
- [ ] Generate filesystem events, polling changes and app-originated notifications together; ensure debouncing coalesces refreshes and rapid navigation cancels stale work.
- [ ] Save a Smart Folder across multiple roots, preview it, relaunch, refresh changed roots, remove a root and delete the definition; results must deduplicate by standardized URL.
- [ ] Verify ranked search exact-name, prefix, partial-name and path matches; combine multiple values within one facet and multiple facet categories.
- [ ] Compare two folders with nested files, empty directories, symlinks, unreadable entries and truncated manifests; ensure symlink targets are never traversed. When SHA-256 is enabled, a changed or unreadable file must fail the comparison rather than fall back to metadata-only equality.
- [ ] Review left-to-right, right-to-left and two-way sync plans; differing entries must remain conflicts and no plan may silently delete/overwrite either side.
- [ ] Apply a copy-only sync plan with a destination created after planning; confirm existing data is not overwritten and the resulting copy is reported.
- [ ] Run duplicate cleanup over hard links, symlinks, changing files, unreadable files and truncated scans; no removal occurs until explicitly selected and confirmed.
- [ ] Modify a duplicate after scanning but before building the plan, and again after planning; verify scan-time identity revalidation skips it and preserves the changed file.
- [ ] Exercise storage analytics cancellation, folder-size limits, largest-file reveal and extension usage on large and permission-restricted trees.
- [ ] Verify per-folder view profiles restore once per folder without overriding user changes made during the current visit.
- [ ] Review operation history for bounded retention, monotonic item/byte progress and absence of raw file paths, credentials and content.
- [ ] Connect SFTP using an SSH config alias and agent; verify listing, path navigation, paging, cancellation, disconnect and that no upload/download/mutation controls are exposed.
- [ ] Run Workspace Tools from a narrow window and with high text scaling; verify every panel remains reachable and scrollable.

These checks are source-backed acceptance targets, not claimed as passed. Live SFTP, filesystem race behavior, VoiceOver, target-volume watching and macOS UI flows require the appropriate macOS environment.


## P0 — Application-wide operations engine (source-backed; execution still required)

- [ ] Open two or more browser windows; submit operations from each and verify one shared FIFO queue, shared active progress, queued count, pause/cancel and no concurrent batch execution.
- [ ] Copy a large regular file and a directory tree; verify native copyfile byte progress advances before the item completes, byte totals remain monotonic, coalesced updates do not lose the final byte delta, and terminal progress reaches 100%.
- [ ] Copy sparse files and files with resource forks/xattrs; verify successful copy, metadata preservation and completed progress even when physical written bytes differ from logical size.
- [ ] Move items on the same volume and across real volumes; verify only actual cross-volume payload copy contributes to the byte denominator.
- [ ] Force one transfer item to fail in a mixed batch; Retry must reprocess only failed items, preserve prior successful outputs, register undo for each retried success and clear stale retry affordances after a newer successful job.
- [ ] In two different windows, perform a copy/move in one and invoke Undo/Redo in the other; verify identity checks and comments/folder-color metadata restoration. Note that the undo stack is not expected to survive process restart.
- [ ] Review mixed file/folder name conflicts; verify per-row Keep both, Skip, Replace and eligible folder Merge. Apply-to-all must offer Merge only when every conflict is mergeable.
- [ ] During conflict review, alter the source or destination (including a nested child of a folder conflict); Replace must fail closed without overwriting the changed item.
- [ ] Replace an existing destination; verify it is preserved in the macOS Bin and undo/redo restores the correct old/new items and folder-color subtree.
- [ ] Merge nested ordinary folders; verify existing nested folders recurse and non-mergeable collisions are preserved as uniquely named copies.
- [ ] Relaunch after leaving a persisted operation record in Preparing/Running/Paused; verify the history is marked Interrupted and progress counters are retained. Automatic resume is not implemented and must not be implied.
- [ ] Verify persisted operation history contains categorical labels only, no paths, filenames or destination names, and stale asynchronous checkpoints cannot decrease byte/item progress.

These are acceptance targets, not test results. The macOS 27 / Xcode 27 CI gate, interactive window tests, VoiceOver/keyboard-only review, real-volume checks and performance benchmark evidence remain open.


## Restart-aware operations and durable Undo/Redo

- [ ] Create a multi-item keep-both copy batch, terminate the app before it starts, relaunch and verify each untouched item is available as Pending.
- [ ] Terminate during a large single-file copy; relaunch must mark that item Needs review, never automatically copy it a second time.
- [ ] Change a pending source, replace its destination folder, or revoke bookmark access before relaunch; Resume must reject that item and preserve existing data.
- [ ] Resume a batch containing both valid pending items and stale/changed items; valid items may proceed while invalid items remain Needs review.
- [ ] Verify completed items are never included in the pending resume set.
- [ ] Rename, move and copy a file; relaunch; apply persistent Undo and then Redo from Tools → Operation Recovery. Verify item identity, stable parent-directory identity and no-overwrite checks.
- [ ] Move an item to the macOS Bin; relaunch; apply Undo and Redo. Verify that the exact binned object is restored and that a replacement path is never overwritten.
- [ ] Replace an existing file; relaunch; apply Undo and Redo. Verify both the displaced item and replacement return to the correct state and that the Bin copy is preserved.
- [ ] Replace a parent directory at the same path or create a conflicting destination before applying a persistent inverse; the action must fail closed.
- [ ] Modify a nested child in a pending source directory without replacing the root directory. Resume must reject the changed source tree and must not copy a mixed snapshot.
- [ ] Modify a child in the destination directory between operations. Stable container identity must still permit the transaction when the directory object is unchanged; replacing the destination directory must fail.
- [ ] Terminate after a persistent undo intent is saved but before the filesystem inverse finishes. On relaunch the entry must be Needs review and its action must be disabled, never silently replayed.
- [ ] Cause a persistent undo to fail due to a changed item or occupied destination. Verify that the record becomes Needs review and can only be dismissed after manual inspection.
- [ ] Open a second browser window while a persistent undo is applying. It must not rerun launch reconciliation or mark the live operation interrupted.
- [ ] Corrupt the durable operation journal. Verify that it is backed up, remains byte-for-byte unchanged, recovery reports an error, and a subsequent store write does not replace it with an empty journal.
- [ ] Place a newer-schema durable journal on disk. Verify that the current build refuses to overwrite it.
- [ ] Create more than the nominal copy-job history limit while all jobs remain pending. Verify that no active/recoverable job is evicted.
- [ ] Verify an unsupported recursive folder merge or non-serializable comment/color composite is absent from the persistent undo journal but remains available through native Undo/Redo in the current session.
- [ ] Verify the recovery sheet remains reachable from Tools after dismissing the one-time launch notice and that a Needs review record can be dismissed without changing filesystem contents.
- [ ] Verify operation bookmarks are stored only in owner-private Application Support data and stale security-scoped bookmarks request re-selection instead of guessing access.
- [ ] Run the complete macOS 27 / Xcode 27 build, strict lint, unit tests and UI tests. Record the exact workflow run, commit SHA, Xcode version, test counts and result bundle; do not infer a pass from source changes.

The source-level regression tests now cover corrupt-journal preservation, interrupted undo intent, one-time launch reconciliation, stable directory identity, nested source changes, active-job retention, Trash undo/redo and grouped replacement undo/redo. All manual and CI checks above remain acceptance targets until a macOS run produces evidence.

Additional source-level coverage and acceptance targets for the follow-through:

- [ ] Perform a cross-volume move; relaunch; Undo must restore the original Bin item and remove only the verified destination copy. Redo must recreate the destination and Bin the original again.
- [ ] Create a file, folder, duplicate and archive; relaunch; supported created-item descriptors must Undo/Redo only while the complete output snapshot remains unchanged.
- [ ] Move a bookmarked item or copy output to a different parent after the operation. Undo must reject it rather than mutate an object that merely happens to resolve at the same URL.
- [ ] Verify the Recovery sheet shows each unresolved copy item, its specific review reason, and working Reveal source / Reveal destination controls.
- [ ] Trigger journal writes from two windows while one save is delayed or fails. Verify mutations remain serialized and a failed save cannot erase a later window's state.
- [ ] Cause a journal write failure and verify the actor snapshot rolls back to the last committed version.
- [ ] Verify the undo history cap prunes only ready records; Applying and Needs review entries remain available for safe reconciliation.
- [ ] On a macOS APFS volume, verify persistence save synchronizes file data and parent-directory metadata; record whether F_FULLFSYNC is supported or falls back to fsync.

The added source tests cover cross-volume descriptor round trips, created-item undo/redo, relocation rejection, per-item review reason persistence, undo review-entry retention and rollback after failed journal writes.


## Personal workflow redesign acceptance (macOS 27)

- Change Git Diff Viewer in Settings between inline and independent window; confirm the chosen mode is used when opening a changed file. In the independent window, toggle Unified and Side by Side and verify additions, deletions, paired edits, context and hunk headers remain legible.
- Open the tab manager and verify selection, new tab, close, move left/right, close other tabs, close to the right, reopen recently closed and detach to a separate window. Confirm tab snapshots/session restoration remain correct.
- Search a small folder and the whole Mac with empty, no-match, many-result, hidden-file and contents-search cases. Switch List/Grid, sort by name/date/size/relevance, multi-select, open, reveal, Quick Look, copy paths and drag items out of grid cards.
- Verify context menu groups preserve every prior action, and that the Options/View Options panels open, close and operate without leaving stale popovers.
- Open Pin Me from the sidebar, verify stats track pinned items, run a whole-Mac lexical search, navigate into nested folders, use existing file/folder actions, return to pins and use Open in Rama. Repeat with more than one Pin Me window and with bookmarked external-volume locations.

Automated source tests cover the new preference enums and Codable window values. These manual scenarios remain required after a completed macOS CI run.

## M15 — Drag/drop, search presentation and keyboard polish

- [ ] Switch Search Mode in Settings between Inline and External. Confirm toolbar search, Command-F, Natural-Language Search and the Options-panel search action follow the choice. External must remain the upgrade default.
- [ ] Enable Dual Pane, focus the secondary pane, and invoke each search entry point. Verify the query appears only in the active pane, uses that pane's folder root and closes without clearing the other pane's search state. Repeat in the primary pane.
- [ ] In Inline mode, verify the query field autofocuses, typing starts cancellable streaming search, current-folder/recursive/whole-Mac scope and content-search controls remain available, Down/Up moves through results, Return opens, Escape closes, and the clear/close controls behave independently.
- [ ] In External mode, verify the resizable Search window retains query, recent searches, facets, sort, List/Grid layout, multi-selection, Quick Look, context actions and whole-Mac Spotlight behavior.
- [ ] Drag multiple selected files/folders onto folders in Grid, List, Columns, Gallery, Search results, the background and custom Favorites. Verify normal drag moves, Option-drag copies, same-folder Option-drag creates a uniquely named duplicate, and collision review/no-replace behavior is preserved.
- [ ] Drag a selected group using the native external-drag handle into Finder, Desktop and another file-URL accepting app. Verify every selected URL arrives, the external operation is copy-only, and the app's source items remain in place.
- [ ] Attempt to drop a folder onto itself or one of its descendants. The target must reject the operation with invalid-drop feedback and the filesystem must remain unchanged. Drop a file onto Favorites and verify it is rejected; drop a folder and verify duplicate favorite entries are not created.
- [ ] Cut files, confirm the source items are visibly dimmed, paste all and partial selections, then replace the system clipboard and verify stale cut styling clears on the next UI refresh. Confirm failed/partial paste leaves only the remaining cut URLs marked.
- [ ] In each content layout, verify arrow navigation, Return-to-open, F2-to-rename, Space Quick Look, Escape selection clearing and Cmd+A. Type into address, search, Quick Open and modal fields and confirm browser shortcuts do not steal text-entry commands.
- [ ] Pin/unpin an item and add/remove Favorites; Undo and Redo must reverse the change. Change the same item's pin/favorite state externally or in another window and verify stale undo refuses to overwrite the newer state.
- [ ] Complete the full XcodeGen, macOS 27 / Xcode 27 strict lint, build, unit and UI test workflow. Record the exact successful run and commit before treating this acceptance section as passed.

