# Decisions

Format: Dxx: title. Context. Decision. Consequences.

D1  Distribution: personal use on the owner's Mac only. No App Store, no notarization. Ad-hoc/local signing. Hardened Runtime OFF. App Sandbox OFF because the integrated terminal and Git need unrestricted access. Revisit only if distribution changes.
D2  Title bar: standard and visible, not hidden. Confirm visually against the v1.1 design reference when supplied.
D3  Git indicator: pill at the trailing end of the tab bar (branch, ahead/behind, state dot), shown only inside a repository.
D4  Keyboard shortcuts are centralized in `ShortcutRegistry`. Tests assert that no combinations collide. Menu items consume the same registry values.
D5  Grid uses separate Folders and Files sections.
D6  Card size presets 1.0x / 1.5x / 2.0x. Corner presets 8 / 12 / 16 / 20; folders are +4 pt.
D7  Tag names are display aliases of the seven standard Finder tag colors. Finder metadata is written as the native extended attribute.
D8  Comments are local to the containing folder and keyed by item name. Renames migrate the key and are undo-aware. Moves outside the source folder leave comments behind. Git sharing is opt-in by the user's own commit of `.rbwm-comments`; RBWM does not share automatically.
D9  Toolbar glyphs are sidebar toggle, View Options and Settings. SF Symbols: `sidebar.left`, `slider.horizontal.3`, `gearshape`.
D10 NAVIGATION is a collapsible sidebar header row.
D11 Star and Pin to Sidebar are available from context menus. Starred accepts any item; Pinned accepts folders only.
D12 Text scaling is an in-app Text Size preference, applied through the `rbwmTextScale` environment value.
D13 Natural-language search (`Cmd-Shift-F`) runs in RBWM through Spotlight `mdfind -interpret`; local filename search remains available.
D14 Terminal is a real SwiftTerm PTY shell. A new shell starts in the active folder. RBWM does not type automatic `cd` commands into a possibly running foreground program. One shell session per drawer; split terminal panes and session persistence are future work.
D15 Comments are oldest first. Edit and Delete are available only for comments authored by the current local user. Replies are one level deep.
D16 Direct dependencies: SwiftTerm 1.19.0. SwiftLint 0.65.1 is the expected lint tool version. `Package.resolved` pins the resolved SwiftTerm and transitive dependencies.
D17 Git binary lookup: Xcode developer directory, `/opt/homebrew/bin/git`, `/usr/local/bin/git`, `/usr/bin/git`, then the Settings override.
D18 Discarding untracked files moves them to the Bin. RBWM never runs `git clean`.
D19 Pull is fast-forward only.
D20 Persistence uses JSON files plus UserDefaults. No database.
D21 Strict concurrency is Targeted. Observable UI models are main-actor isolated; services are actors or Sendable structs.
D22 Sidebar Favorites accept folders dropped on the Favorites section. Custom favorite rows can be reordered by dragging.
D23 Dropping files/folders onto a custom Favorites row transfers them into that folder through the same safe content-volume rule as other moves.
D24 Only folders can be added to Favorites. Files are rejected with an explanatory message.
D25 Custom favorites can be removed. Built-in rows cannot be deleted.
D26 Custom Favorites order and references are stored in `sidebar.json` using bookmarks.
D27 `project.yml` is the source of truth for XcodeGen settings. Personal build keeps ad-hoc signing, Hardened Runtime OFF and App Sandbox OFF.
D28 XcodeGen-owned project files (`project.pbxproj`, user state and the generated shared scheme) are ignored and regenerated from `project.yml`; `Package.resolved` is committed to preserve the dependency graph.
D29 Minimum deployment target is macOS 26.0 in XcodeGen and `LSMinimumSystemVersion`. No feature requiring a post-26 SDK/API is intentionally used. Deployment target is a minimum, not a maximum-version gate.
D30 Custom Quick Actions are user-authored shell commands run through `/bin/zsh -lc` with the user's macOS permissions. Selected paths are supplied in `RBWM_SELECTED_PATHS` (newline-delimited) and `RBWM_SELECTED_PATHS_JSON` (JSON array), not string-interpolated into the command. The UI warns users to add only trusted commands.
D31 Finder file Services and URL opening forward file URLs to the active RBWM window.
