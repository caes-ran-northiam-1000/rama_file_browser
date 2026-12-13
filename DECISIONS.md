# Decisions

Format: Dxx: title. Context. Decision. Consequences.

D1  Distribution: personal use on the owner's Mac only. No App Store, no notarization. Ad-hoc/local signing. Hardened Runtime OFF. App Sandbox OFF for the current direct-filesystem and trusted user-authored Quick Action model; the embedded terminal and Git are disabled in Core. Revisit signing, sandbox and entitlements before distribution changes.
D2  Title bar: standard and visible, not hidden. Confirm visually against the v1.1 design reference when supplied.
D3  Git indicator: pill at the trailing end of the tab bar (branch, ahead/behind, state dot), shown only inside a repository.
D4  Keyboard shortcuts are centralized in ShortcutRegistry. Tests assert that no combinations collide. Menu items consume the same registry values.
D5  Grid uses separate Folders and Files sections.
D6  Card size presets 1.0x / 1.5x / 2.0x. Corner presets 8 / 12 / 16 / 20; folders are +4 pt.
D7  Tag names are display aliases of the seven standard Finder tag colors. Finder metadata is written as the native extended attribute.
D8  Comments are local to the containing folder and keyed by item name. Renames migrate the key and are undo-aware. Moves outside the source folder leave comments behind. Git sharing is opt-in by the user's own commit of .rbwm-comments; RBWM does not share automatically.
D9  Toolbar glyphs are sidebar toggle, View Options and Settings. SF Symbols: sidebar.left, slider.horizontal.3, gearshape.
D10 NAVIGATION is a collapsible sidebar header row.
D11 Star and Pin to Sidebar are available from context menus. Starred accepts any item; Pinned accepts folders only.
D12 Text scaling is an in-app Text Size preference, applied through the rbwmTextScale environment value.
D13 Natural-language search (Cmd-Shift-F) runs in RBWM through Spotlight mdfind -interpret; local filename search remains available.
D14 Terminal is a real SwiftTerm PTY shell. A new shell starts in the active folder. RBWM does not type automatic cd commands into a possibly running foreground program. One shell session per drawer; split terminal panes and session persistence are future work.
D15 Comments are oldest first. Edit and Delete are available only for comments authored by the current local user. Replies are one level deep.
D16 Historical Developer Edition dependency: SwiftTerm 1.19.0. SwiftTerm is not an active Core target dependency; terminal source is retained but excluded. SwiftLint is a development tool, not a runtime dependency.
D17 Git binary lookup: Xcode developer directory, /opt/homebrew/bin/git, /usr/local/bin/git, /usr/bin/git, then the Settings override.
D18 Discarding untracked files moves them to the Bin. RBWM never runs git clean.
D19 Pull is fast-forward only.
D20 Persistence uses JSON files plus UserDefaults. No database.
D21 Strict concurrency is Targeted. Observable UI models are main-actor isolated; services are actors or Sendable structs.
D22 Sidebar Favorites accept folders dropped on the Favorites section. Custom favorite rows can be reordered by dragging.
D23 Dropping files/folders onto a custom Favorites row transfers them into that folder through the same safe content-volume rule as other moves.
D24 Only folders can be added to Favorites. Files are rejected with an explanatory message.
D25 Custom favorites can be removed. Built-in rows cannot be deleted.
D26 Custom Favorites order and references are stored in sidebar.json using bookmarks.
D27 project.yml is the source of truth for XcodeGen settings. Personal build keeps ad-hoc signing, Hardened Runtime OFF and App Sandbox OFF.
D28 XcodeGen-owned project files (project.pbxproj, user state and the generated shared scheme) are ignored and regenerated from project.yml; Package.resolved is committed to preserve the dependency graph.
D29 Minimum deployment target is macOS 26.0 in XcodeGen and LSMinimumSystemVersion. No feature requiring a post-26 SDK/API is intentionally used. Deployment target is a minimum, not a maximum-version gate.
D30 Custom Quick Actions are user-authored shell commands run through /bin/zsh -lc with the user's macOS permissions. Selected paths are supplied in RBWM_SELECTED_PATHS (newline-delimited) and RBWM_SELECTED_PATHS_JSON (JSON array), not string-interpolated into the command. The UI warns users to add only trusted commands.
D31 Finder file Services and URL opening forward file URLs to the active RBWM window.
D32 Duplicate detection is informational and read-only. It first groups regular files by size, then compares streaming SHA-256 digests; package descendants and symbolic links are excluded and hidden files follow the user's visibility setting.
D33 The Get Info metadata service reads Foundation resource values and file attributes without reading document content. Unsupported metadata is unavailable rather than inferred.
D34 Split-pane browsing is intentionally excluded. Independent tabs and windows are the only multi-location workspace model; avoid duplicate pane focus, assignment and session state.
D35 Activity history retains at most 500 local events. It stores action category, timestamp, short action text and optional path/detail, never file contents or comment text. Export is explicit CSV; clearing requires confirmation.
D36 CI targets macOS 26 Apple Silicon and Intel hosted runners. It runs strict SwiftLint and Xcode unit/UI tests and preserves result bundles.
D37 Performance tests are opt-in and use generated 10k/50k directory fixtures plus sorting metrics. They record results but do not enforce timing thresholds until stable baselines exist.
D38 Release automation creates a draft personal-use release only. Artifacts are ad-hoc signed, unnotarized ZIPs with SHA-256 checksums; the workflow does not enable public or enterprise distribution.

D39 Open folder in Terminal is a direct toolbar action. It launches macOS Terminal at the active tab's resolved folder using `/usr/bin/open` with separate arguments; it does not invoke a shell or interpolate paths into a command string.
