# Rama File Browser

RBWM is a native, local-first macOS file browser built with SwiftUI. **The minimum supported operating system is macOS 26.0.** Xcode selects the SDK used for each build; the deployment target remains 26.0 even when building with a newer SDK. The source is intended to use APIs available on macOS 26.0 and does not intentionally require macOS 27-only APIs. A deployment target is a minimum, not a maximum, so the app may also run on later macOS releases.

## Features

- Multi-tab browser with back/forward/up navigation, per-tab view/sort/filter state and session restoration.
- Sidebar navigation for mounted volumes, built-in folders, custom favorites, Recents, Starred, Pinned and Finder tags.
- Grid, List, Columns and Gallery views; folders-first sorting; card size/corner presets; adjustable text scaling; hidden-file controls.
- File operations: create folder, rename, duplicate, copy/move, Finder Bin, name-collision handling and native UndoManager integration.
- Debounced folder watching for changes made outside RBWM.
- Local search in the current folder, recursively, and through Spotlight; type/date/size/tag/comment filters.
- Local folder comments with replies, owner-only edit/delete and rename migration.
- Custom Quick Actions, recent activity, file inspector, Finder Services and URL/file opening.

## Temporarily disabled integrations

RBWM Core does not include SwiftTerm in the generated Xcode project and does not run Git status scans, repository discovery, or Git polling. Terminal and Git UI entry points are hidden. The implementation sources remain available for a later Developer Edition; the terminal view and Git panel are excluded from the active target. Previously saved Git sort/filter preferences are ignored while Git is disabled, so they cannot hide browser results.

`RBWM/App/FeatureFlags.swift` records the Core feature configuration. Directory listing/search and browser filtering/sorting run as cancellable or background work, directory watcher refreshes are debounced, and thumbnails use a bounded cache and cancellation. Directory listing currently returns a complete folder snapshot rather than streaming rows; the first-window and large-directory performance targets remain goals, not benchmark results.

## Requirements

- macOS 26.0 or later.
- An Xcode release with a macOS SDK that supports deployment to macOS 26.0, plus command-line build tools.
- XcodeGen and SwiftLint.

Install the tools with Homebrew:

```sh
brew install xcodegen swiftlint
```

## Build and test

From the project root:

```sh
xcodegen generate
chmod +x scripts/ci.sh
./scripts/ci.sh
```

The CI script regenerates `RBWM.xcodeproj` from `project.yml`, runs strict SwiftLint and builds/tests the shared `RBWM` scheme. Xcode products are placed under `build/<Configuration>/`; the Debug app is `build/Debug/Rama File Browser.app`. Project settings belong in `project.yml`; the generated `.xcodeproj` is not the source of truth. The Core app currently has no Swift package dependencies.

Run the app from Xcode with the `RBWM` scheme, or open the generated `RBWM.xcodeproj` after running XcodeGen.

## Data and security model

RBWM is configured for personal use on the owner's Mac: ad-hoc/local signing, no App Store distribution, no notarization, App Sandbox disabled and Hardened Runtime disabled. It is not configured as a distributable signed product.

- Preferences and session state are stored in `UserDefaults`.
- Recents, collections, favorites, comments and activity use local JSON/plist files under `~/Library/Application Support/RBWM` or the containing folder's `.rbwm-comments` file.
- File content remains in its original location unless the user explicitly moves, copies, renames or sends it to the Bin.
- The app does not run background telemetry. Spotlight queries are local. Git Pull/Push can contact the selected repository's configured remote only when explicitly invoked.
- The terminal and custom Quick Actions execute with the current macOS user's permissions. Custom shell commands must be user-authored and trusted. Selected paths are passed through `RBWM_SELECTED_PATHS` (newline-delimited convenience form) and `RBWM_SELECTED_PATHS_JSON` (JSON array), never interpolated into the command string.

## Important behavior and current boundaries

- Embedded terminal and Git operations are intentionally unavailable in RBWM Core. Their source is retained but inactive.
- Comments are keyed by item name within a folder. Renames re-key comments and participate in undo. Moving an item outside its original folder intentionally leaves the original folder's comments as an orphan, matching the recorded D8 policy.
- Global search uses macOS Spotlight (`mdfind`) and falls back to a local walk of the home directory when Spotlight returns no matches. Spotlight's `-interpret` behavior still needs manual validation on the target macOS installation.
- The design reference `rbwm_file_browser_design.txt` v1.1 and Coding Agent Brief v3 were referenced by the original notes but were not included in the uploaded project. Exact pixel-level design comparison therefore remains a manual task once those references are available.

## Project documents

- `project.yml` — XcodeGen source of truth.
- `DECISIONS.md` — architectural and product decisions.
- `OPEN_QUESTIONS.md` — decisions and manual checks still open.
- `PROJECT_STATUS.md` — implementation inventory and verification boundary.
- `TESTING.md` — automated and manual acceptance checklist.
