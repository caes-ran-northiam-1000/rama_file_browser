# Rama File Browser

RBWM is a native, local-first macOS file browser built with SwiftUI. **The minimum supported operating system is macOS 26.0.** Xcode selects the SDK used for each build; the deployment target remains 26.0 even when building with a newer SDK. The source is intended to use APIs available on macOS 26.0 and does not intentionally require macOS 27-only APIs. A deployment target is a minimum, not a maximum.

## Features

- Multi-tab browser with back/forward/up navigation, per-tab view/sort/filter state and session restoration.
- Sidebar navigation for mounted volumes, built-in folders, custom favorites, Recents and Smart Folders.
- Grid, List and Columns views; folders-first sorting; card size/corner presets; adjustable text scaling; hidden-file controls.
- File operations: create folder/file, rename, preview-first batch rename, duplicate, copy/move, Finder Bin, name-collision handling, staged rename rollback and native UndoManager integration.
- Rich Get Info metadata: type/UTI, logical and allocated size, creation/modification/access dates, owner/group, POSIX permissions, volume, inode/link count, read/write/execute access and symbolic-link destination when available.
- Debounced folder watching for changes made outside RBWM.
- Local search in the current folder, recursively, and through Spotlight; type/date/size/comment filters; persistent Smart Folders preserve query and filter settings.
- Per-folder item comments with replies, owner-only edit/delete, cross-process file locking and item-rename migration. Comment data is held in a private per-Mac Application Support store, not written into browsed folders.
- Activity history with up to 500 local events, search/type filters, CSV export and explicit clear action.
- Open the active folder in macOS Terminal from the top toolbar using the system `open` application.
- Custom Quick Actions, operation progress/cancellation, Finder Services and URL/file opening.

## Temporarily disabled integrations

RBWM Core does not include SwiftTerm in the generated Xcode project and does not run Git status scans, repository discovery or Git polling. The embedded terminal drawer and Git UI are disabled. The separate toolbar `T` action remains available: it opens the selected tab's folder in macOS Terminal through `/usr/bin/open`, passing the folder path as its own process argument. Implementation sources for the embedded terminal and Git panel remain available for a later Developer Edition but are excluded from the active target. Previously saved Git sort/filter preferences are ignored while Git is disabled, so they cannot hide browser results.

RBWM/App/FeatureFlags.swift records the Core feature configuration. Directory listing, search, metadata retrieval and browser filtering/sorting run as background or cancellable work. Thumbnails use a bounded cache and cancellation. Directory listing currently returns a complete folder snapshot rather than streaming rows; the large-directory benchmarks measure current behavior but do not imply incremental loading. Filtering precomputes calendar boundaries per listing, and Git-status sorting precomputes each row's rank before sorting.

## Requirements

- macOS 26.0 or later.
- An Xcode release with a macOS SDK that supports deployment to macOS 26.0, plus command-line build tools.
- XcodeGen, SwiftLint and ShellCheck.

Install the tools with Homebrew:

~~~sh
brew install xcodegen swiftlint shellcheck
~~~

## Build and test

From the project root:

~~~sh
xcodegen generate
swiftlint lint --strict
./scripts/ci.sh
~~~

The CI script regenerates RBWM.xcodeproj from project.yml, validates the plist and shell scripts, runs ShellCheck and strict SwiftLint, enables code coverage, and builds/tests the shared RBWM scheme, including unit and UI tests. Set RESULT_BUNDLE=/path/to/results.xcresult to preserve an Xcode result bundle.

The GitHub Actions workflow runs the same build and test on macOS 26 Apple Silicon for pushes to main and further_development and pull requests to main. The 10,000/50,000-file performance job is opt-in through a manual workflow dispatch (run_performance=true):

~~~sh
./scripts/benchmark.sh
~~~

The tests skip performance measurements unless RBWM_RUN_PERFORMANCE_TESTS=1 is present. The benchmark script sets it and writes an .xcresult bundle.

Xcode products are placed under build/<Configuration>/; the Debug app is build/Debug/Rama File Browser.app. Project settings belong in project.yml; the generated .xcodeproj is not the source of truth. The Core app currently has no Swift package dependencies.

## Data and security model

RBWM is configured for personal use on the owner's Mac: local/ad-hoc signing, no App Store distribution, no notarization, App Sandbox disabled and Hardened Runtime disabled. It is not configured as a generally distributable signed product.

- Preferences and per-window sessions are stored in UserDefaults. Session schema v5 persists ordinary tab state and migrates earlier single- and dual-pane sessions.
- Recents, favorites, Smart Folders and activity use versioned local JSON files under ~/Library/Application Support/RBWM. Persistence filenames are restricted to a single path component; the directory is set to owner-only `0700` and JSON files to owner-only `0600`. Legacy unwrapped JSON remains readable and is upgraded on save; corrupt or unsupported files are backed up before safe defaults are used.
- Comments are stored as versioned JSON under ~/Library/Application Support/RBWM/Comments, keyed by filesystem identity (device, inode and birth time) so same-volume folder renames and moves preserve them. Older path-keyed records migrate on first read. A private advisory lock under Application Support serializes cooperating RBWM processes; no comment or lock files are created in browsed folders. Legacy .rbwm-comments files are read for migration and are never deleted.
- Metadata inspection reads filesystem metadata only; it does not read document content.
- File content remains in its original location unless the user explicitly moves, copies, renames or sends it to the Bin.
- Activity history stores bounded action labels, paths and optional short details, not file contents or comment text. Legacy values are bounded on load as well. CSV export quotes fields and prefixes formula-like text to reduce spreadsheet formula injection; exported paths still reveal local filesystem information. It is local and can be cleared by the user.
- The app does not run background telemetry. Spotlight queries are local. Git Pull/Push can contact a selected repository's configured remote only when explicitly invoked.

The toolbar and folder context-menu Terminal actions open Terminal.app at the active or selected folder; the embedded SwiftTerm shell remains disabled in Core. Custom Quick Actions execute with the current macOS user's permissions and must be user-authored and trusted. Selected paths are passed through RBWM_SELECTED_PATHS (newline-delimited convenience form) and RBWM_SELECTED_PATHS_JSON (JSON array), never interpolated into the command string.

## Important behavior and current boundaries

- The embedded terminal drawer and Git operations are intentionally unavailable in RBWM Core. The top-toolbar `T` action and folder context menus open Terminal.app externally at the selected folder.
- Batch rename validates every target before mutation, stages items through unique temporary names to support swaps, and attempts rollback on failure. Associated comments are migrated as one locked transaction and participate in undo.
- Compression is staged under a unique temporary name and finalized only after the archive tool succeeds; it does not overwrite a destination created during compression.
- Some metadata fields (notably access date, volume, inode and ownership) are filesystem-dependent and may be unavailable on network, removable, APFS snapshots or permission-restricted volumes.
- Comments are keyed by canonical folder path and item name in a private store on this Mac. Renaming or batch-renaming an item within the same folder migrates its comment key and participates in undo. Renaming or moving the containing folder changes its canonical path and currently detaches its previous comments; folder-identity migration is a planned refinement. Comments do not sync or travel with Git. Legacy .rbwm-comments files are migration inputs only.
- Global search uses macOS Spotlight (mdfind). A successful zero-result query remains empty; the app falls back to a local home-directory walk only when Spotlight cannot run or returns an error. Spotlight's `-interpret` behavior still needs manual validation on the target macOS installation.
- The design reference rbwm_file_browser_design.txt v1.1 and Coding Agent Brief v3 were referenced by original notes but were not included in the supplied project. Exact pixel-level design comparison therefore remains a manual task once those references are available.

## Keyboard shortcuts

RBWM supports Finder-style shortcuts for windows and tabs, file actions, navigation, and the available browser views. `⌘W` closes the active tab, or the window when it is the last tab; `⌥⌘W` closes all visible windows. `⌘Y` and Space open Quick Look for the selected item. `⌘1`, `⌘2` and `⌘3` switch between Grid, List and Columns; Gallery is not supported.

Other supported shortcuts include `⌘N` new window, `⌘T` new tab, `⌘,` settings, `⌘O` open selection, `⌘I` Get Info, `⌘P` print, `⌘F` search, `⌘C`/`⌘X`/`⌘V` copy/cut/paste, `⌥⌘V` move clipboard items here, `⌘D` duplicate, `⌘⌫` move to Bin, `⇧⌘⌫` empty Trash after confirmation, `⇧⌘N` new folder, `⌃⌘N` create a folder containing the selected items, Return rename, `⌘A` select all, and `⇧⌘.` toggle hidden files. Navigation includes `⌘↑` parent, `⌘↓` open selection, `⌘[`/`⌘]` back/forward, `⇧⌘G` Go to Folder, `⌘K` Connect to Server, `⇧⌘H` Home, and Finder's Desktop, Downloads, Documents, Applications, Utilities, iCloud Drive, Recents, Network and Computer shortcuts. `⌘R` shows the original of a selected macOS alias. View controls include `⌥⌘S` sidebar, `⌥⌘P` path bar, `⌘/` status bar, `⌘J` view options and `⌥⌘T` toolbar.

The app retains Finder's native Undo/Redo commands. Unsupported actions such as Gallery view and Finder color tags are not assigned shortcuts.

## Release engineering

Tags matching v<MARKETING_VERSION> trigger the personal-use release workflow. It runs CI, archives the app, produces a ZIP and SHA-256 checksum, and opens a **draft** GitHub release for review. The archive is ad-hoc signed and not notarized; users may need to explicitly approve the app in macOS Gatekeeper. This pipeline does not constitute public, enterprise or App Store distribution.

See RELEASE.md before creating a tag.

## Project documents

- project.yml — XcodeGen source of truth.
- ARCHITECTURE.md — module boundaries, state ownership and data flows.
- DECISIONS.md — architectural and product decisions.
- OPEN_QUESTIONS.md — decisions and manual checks still open.
- PROJECT_STATUS.md — implementation inventory and verification boundary.
- TESTING.md — automated and manual acceptance checklist.
- RELEASE.md — tag, archive and personal-use release process.
- SECURITY.md — local data handling, filesystem guarantees and executable integration boundaries.
