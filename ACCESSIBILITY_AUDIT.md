# Accessibility and keyboard-only acceptance

This is a manual macOS 27 acceptance checklist. Do not mark an item complete from source inspection alone. Record Mac model, macOS build, app revision, VoiceOver version and unresolved issues.

## Automated support added on alfa

- ShortcutRegistryTests checks shortcut uniqueness and preserves Quick Open (Command-Shift-P) separately from Print (Command-P).
- Quick Open now exposes stable query/result identifiers and a keyboard flow test for opening, filtering, arrow navigation, Return and Escape.
- Inspector, large-text, ZIP, Git-history, GitHub-status and diff surfaces expose stable identifiers where automation or audit inspection needs them.
- Shared UI motion uses short, state-driven transitions and honours the system Reduce Motion setting at the window root and individual animation modifiers.

## Keyboard-only sweep

- [ ] Navigate sidebar destinations and Favorites; focus and selection are independently visible.
- [ ] Create/select/reorder/close/reopen tabs. Control-Tab and Control-Shift-Tab cycle in both directions.
- [ ] Operate Grid, List, Columns and Gallery; keyboard selection remains visible and Gallery follows it.
- [ ] Toggle Dual Pane and focus Primary/Secondary with Control-Option-1/2; verify each pane's selection and navigation remains independent.
- [ ] Use the pane Transfer menu to copy/move selected items to the opposite folder and confirm the usual conflict/no-replace safety behavior.
- [ ] Open Workspace Tools, connect to an SSH alias, navigate remote folders, inspect metadata, load another page, cancel and disconnect the read-only SFTP session.
- [ ] Open Quick Open with Command-Shift-P; filter, use arrows, Return and Escape. Confirm Command-P remains Print.
- [ ] Search plain text and ext:, -ext:, path: and -path: filters. Correct malformed quoted input without losing focus.
- [ ] Change sort direction and combine filters; focus must not jump to an unrelated control.
- [ ] Use Git Changes, Branches, History and Worktrees without a pointer. Stage/unstage, inspect a diff/commit, create/remove a safe worktree and refresh GitHub status.
- [ ] Open file history/blame, folder size, large text preview and ZIP inspection/extraction from the Info inspector. Dismiss each sheet and verify focus returns to the originating item.
- [ ] Trigger a meaningful error (untracked history, unreadable folder, ZIP64/symlink ZIP, GitHub authorization denial) and ensure it is reachable.
- [ ] Resize diff/preview/archive sheets at laptop and large-display sizes.

## VoiceOver sweep

- [ ] Sidebar rows announce name, destination, selected state and available actions.
- [ ] Tabs announce title, selected state, close action and reorder affordance.
- [ ] Grid cards, list rows, columns and Gallery announce file/folder kind and relevant metadata.
- [ ] Toolbar icons and icon-only buttons have meaningful labels and hints.
- [ ] Search controls announce scope and content-search state.
- [ ] Quick Open results announce full path, file/folder kind and selection. Result-count changes are not excessively noisy.
- [ ] Progress indicators announce listing, archive inspection, folder-size calculation and large-file seeking.
- [ ] Diff additions/removals remain understandable without color alone; text is selectable.
- [ ] Errors remain discoverable long enough to be announced.

## Display and motion preferences

- [ ] Increase Contrast preserves visible focus, selection, separators, badges and diff status.
- [ ] Reduce Motion suppresses non-essential animation without removing status feedback.
- [ ] Text scaling works across sidebar, tabs, path bar, cards, list, columns, inspector, Git panels and sheets.
- [ ] Long names/paths, narrow windows and high text scaling do not hide essential controls.
- [ ] Verify Light and Dark appearances.

## Result log

| Date | macOS build | Mac/display | VoiceOver version | Revision | Outcome / issues |
|---|---|---|---|---|---|
| | | | | | |

VoiceOver speech, actual focus traversal, Increase Contrast, Reduce Motion and real keyboard-only dead ends require a live macOS session. Automated identifiers and UI tests do not replace this audit.
