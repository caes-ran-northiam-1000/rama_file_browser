# RBWM project status

## Platform baseline

- Minimum deployment target: **macOS 26.0** in both `project.yml` and `Info.plist`.
- The source compatibility baseline is macOS 26.0. The SDK version is selected by the installed Xcode and may be newer than 26; no macOS 27-only API is intentionally required.
- Apple deployment targets define a minimum, not a maximum. The build is not artificially blocked on later macOS releases.

## Implementation inventory

| Milestone | Implementation status | Main implementation |
|---|---|---|
| M0 — Project setup | Implemented | XcodeGen project without external Swift packages, assets, app entry, CI script and app metadata. |
| M1 — Window and browsing | Implemented in source; manual verification required | Window shell, sidebar, mounted volumes, favorites, path bar, navigation history, loading/error states, file listing and debounced directory watcher. |
| M2 — Visual quality | Implemented in source; design comparison pending | Squircle cards, folder/file sections, semantic light/dark colors, generated app icon, card size/corner presets and adjustable text scaling. Exact visual sign-off needs the missing design reference. |
| M3 — Tabs | Implemented in source; manual verification required | Multi-tab navigation, independent state snapshots, closed-tab restoration and persisted selection/order. |
| M4 — File operations | Implemented in source; manual verification required | Create, rename, duplicate, copy/move, Bin, collision handling, cross-volume safety, undo and filesystem watching. |
| M5 — Terminal | Temporarily disabled in Core | Terminal UI source is retained but excluded from the active target; SwiftTerm is not a project dependency. |
| M6 — Git | Temporarily disabled in Core | Git panel source is retained but excluded from the active target; startup status scans, automatic refreshes and Git UI entry points are removed. Git service and tests remain available in source. |
| M7 — Comments | Implemented in source; multi-user workflow not claimed | Folder-local comments, replies, oldest-first display, owner-only edit/delete, rename migration and local persistence. Moving outside the source folder leaves comments there. |
| M8 — Menus and shortcuts | Implemented in source; manual shortcut verification required | Menu commands, centralized shortcut registry with uniqueness test, context menus, file-opening panel and Finder Services entry. |
| M9 — Alternate views | Implemented in source; visual verification required | Grid, List, Columns, Gallery, shared sorting, selection and context actions. |
| M10 — Search and filters | Implemented in source; Spotlight verification required | Current-folder, recursive and Spotlight search; hidden-file option; type/date/size/tag/comment filters; Starred, Pinned and Recents collections. Saved Git filters are ignored while Git is disabled. |
| M11 — Quick Actions and Settings | Implemented in source; manual safety verification required | Settings tabs, live card/text/hidden-file updates, user-authored shell actions with newline and JSON path environment variables, recent activity and inspector. Activity history is loaded when Quick Actions is opened, not during initial window presentation. |
| M12 — System integration and release | Partially implemented | App icon, URL/file open handling, Finder Service registration and personal-use build settings. Notarization, App Store packaging and sandboxed distribution are intentionally out of scope. |

## Safety characteristics

- File removal uses the macOS Bin; there is no permanent-delete action in the browser.
- Git discard is limited to tracked working-tree changes. Untracked items are moved to the Bin after confirmation. `git clean` is never invoked.
- Git Pull is fast-forward only.
- Cross-volume moves copy first and only then attempt to send the original to the Bin. Unknown volume IDs are treated conservatively as cross-volume.
- Custom Quick Actions run with the current user's permissions. Settings explicitly warns that user-authored commands can access local files and accounts.
- The app does not use a remote service or database for its normal browsing and metadata functions.

## Verification boundary

On macOS 27.3, a controlled Debug build measured 78.9 MB peak physical footprint at idle and 189.4 MB peak while browsing a 50,000-file fixture; the reported 50+ GB spike was not reproduced. These are local observations, not performance benchmarks. Directory loading still materializes complete URL and `FileItem` arrays and sorted presentation arrays, so memory scales with directory size; incremental large-directory browsing remains unimplemented. The local CI script passed: XcodeGen, SwiftLint, all 119 unit tests and all 4 UI tests succeeded.

Run `xcodegen generate` and `./scripts/ci.sh` on macOS 26.0+ before relying on the final bundle. The generated `project.pbxproj` and per-user Xcode state are regenerated from `project.yml`.

## External references not present in the upload

The supplied notes refer to `rbwm_file_browser_design.txt` v1.1 and Coding Agent Brief v3, but these source documents were not included in the uploaded ZIP. The structure and decisions in this project follow the supplied notes; exact mockup fidelity and every specification detail cannot be independently reconciled without those references.
