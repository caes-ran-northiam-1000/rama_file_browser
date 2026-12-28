# Rama File Browser

RBWM is a native, local-first macOS file browser built with SwiftUI. **The minimum supported operating system is macOS 27.0.** The project deployment target and generated app metadata are both set to 27.0. Hosted builds use the Xcode 27 toolchain on macOS 27; the deployment target is a minimum, not a maximum.

## Features

- Multi-tab and dual-pane browser with independent navigation, selection and view state per pane; back/forward/up navigation; session restoration; and up to 20 named workspaces that save and restore tab collections and both pane snapshots.
- Sidebar navigation for mounted volumes, built-in folders, custom favorites and Recents, with contextual actions, reorderable favorites and folder drop destinations.
- Grid, List, Columns and Gallery views; folders-first sorting; drag-marquee multi-selection in Grid; multi-item in-app drag/drop into folders across views; count-aware drag previews; and native AppKit multi-item drag-out to Finder, Desktop and compatible external apps. Same-context drops move by default, Option-drag copies, and same-folder copies use safe duplicate names. Custom Favorites accept folder drops and remain reorderable; card size/corner presets, adjustable text scaling and hidden-file controls are also available.
- Persistent app-local folder color labels, available from file and sidebar context menus.
- Configurable Search Mode (External remains the compatibility default): Inline keeps search in the active browser pane, while External opens the resizable standalone Search workspace. ⌘F and the Options-panel search entry follow the preference in the active pane; inline search supports current-folder, recursive and whole-Mac scopes, content search, Spotlight, recent-query reuse, facets, result sorting, List/Grid layouts, multi-selection, Quick Look and grouped context actions.
- A dedicated Pin Me window with a pinned-items overview, folder/file/storage statistics, a separate whole-Mac lexical search entry, and a full Rama browser canvas for navigating and managing pinned folders. “Open in Rama” opens the current folder in a regular browser window.
- A card-based tab manager for switching, closing, reordering, reopening and detaching tabs, with up to ten persistent pinned tabs restored on launch. Git is available inline or in a full standalone workspace, with Changes, Branches, History and My Repo tabs. My Repo browses owned public repositories for the connected GitHub account, searches and sorts them, surfaces repository/star/fork/issue and language insights, creates public repositories with optional README initialization, and edits descriptions, homepage, Issues and Wiki settings. The existing `public_repo read:user` OAuth grant is retained; private-repository access and repository deletion are not exposed. Git diff presentation is independently configurable between inline and a resizable window with unified or side-by-side layout.
- File operations: create folder/file, rename, preview-first batch rename, duplicate, copy/move, Finder Bin, case-aware name-collision handling and staged rename rollback. One application-wide FIFO queue and native UndoManager are shared across browser windows for the current process. Copy, duplicate and cross-volume moves report write-confirmed byte deltas through macOS `copyfile` callbacks, with coalesced progress, throughput and ETA. Copy/move conflict review offers Keep both, Skip, Replace (preserving the displaced item in the macOS Bin) and compatible ordinary-folder merge. The private recovery journal persists allow-listed bookmarks and filesystem identities for eligible keep-both copy batches; source-tree metadata snapshots detect nested changes, stable destination-folder identity tolerates legitimate child updates, and only untouched pending items resume after revalidation. In-flight or ambiguous copies require item-level review with a reason and Finder reveal actions, and are never replayed automatically. Persistent Undo/Redo descriptors cover rename, same- and cross-volume move, copy, duplicate, compress/archive output, create, Trash and supported replacement transactions. Native UndoManager also reverses session-local Favorites and pinned-item changes after checking that their state has not changed elsewhere. Undo intent is saved before filesystem mutation; an interrupted or failed journal transition becomes review-only, and corrupt/newer journals are not replaced with empty state. Journal writes are serialized across windows, roll back in-memory mutations on failed persistence, and flush the atomic file plus directory entry before reporting success. Grouped inverses run in reverse transaction order. Non-serializable composites such as comment/color changes and recursive folder merges remain session-only. Recovery is available at Tools → Operation Recovery. The generic retry action is disabled for filesystem transfers whose post-publication result could be ambiguous.
- Native Finder integration: Finder tag read/toggle/clear, batch tag actions over the current multi-selection and multi-tag filtering (OR within tags, AND with other filter groups), Open With application discovery, Share, Reveal in Finder and Quick Look.
- Workspace Tools add storage analytics, multi-root folder comparison, copy-only sync planning, duplicate cleanup planning, per-folder view profiles, a searchable command palette and a read-only OpenSSH SFTP browser. Destructive duplicate cleanup requires explicit approved URLs and revalidates the device/inode/birth/modification/change-time/size identity captured during hashing before moving an item to the Bin. Folder SHA-256 comparison fails closed when a file changes or cannot be read; it does not silently substitute metadata equality.
- Rich Get Info metadata: type/UTI, logical and allocated size, creation/modification/access dates, owner/group, POSIX permissions, volume, inode/link count, read/write/execute access and symbolic-link destination when available. Folder analysis includes top file types, largest files and exact-content duplicate candidates, with Finder reveal actions.
- Shared, debounced filesystem-change coordination combines native directory-watch events, adaptive metadata polling and app-originated change notifications across windows.
- Local filename search in the current folder, recursively, and through Spotlight; optional content search can match allow-listed UTF-8 text files up to 2 MiB in local scopes, while whole-Mac searches use Spotlight's existing text index. Binary and oversized local files are skipped. Type/date/size/comment filters are available. Large folder views progressively populate from cancellable, back-pressured batches.
- Smart Folders can save local search definitions across multiple user-selected roots, with preview, refresh-on-open and reusable filters from Workspace Tools. Global-scope saved searches execute once rather than repeating the same machine-wide query per root.
- Per-folder item comments with replies, owner-only edit/delete, cross-process file locking, item-rename migration and folder identity that survives same-volume renames. Comment data is held in a private per-Mac Application Support store, not written into browsed folders.
- Git repository status and a right-side squircle Git panel with Changes, Branches and History tabs. Unstaged diffs and commit patches use locally bundled Shiki syntax highlighting while retaining added/removed row colors. Commit history loads 20 commits at a time with a Load more action; selecting a commit opens author, date, message, change summary and patch details. Branch management lists local and remote-tracking branches, creates and switches local branches, creates remote branches from a branch or commit, renames remote branches atomically when supported by the server, safely deletes remote branches with stale-ref checks, configures upstreams (creating a same-name remote branch when one is missing), fetches, pushes, fast-forward-pulls and safely deletes local branches. Bring merges multiple selected local or remote branches into a chosen local target after fetching remote sources; it requires a clean working tree, leaves the target checked out and stops with visible conflict details without discarding changes. GitHub Device Flow authenticates existing HTTPS remotes, retrieves the account login for display, and stores credentials in Keychain.
- Activity history with up to 500 local events, search/type filters, CSV export and explicit clear action.
- Privacy-safe diagnostics export with app/OS/build information, feature flags and aggregate local counts; excludes file paths, names, search terms, comments, credentials and document contents.
- Open the active folder in macOS Terminal from the top toolbar using the system `open` application.
- Custom Quick Actions, operation progress/cancellation, Finder Services and URL/file opening.

## Temporarily disabled integrations

RBWM Core includes the Git status service and Git panel. Repository status is loaded for the active tab and refreshed after folder changes, explicit Git actions and executable-path setting changes. The Git executable can be auto-detected or explicitly selected in Settings. Git network operations such as Pull and Push run only after an explicit user action. Users can connect a GitHub account from Settings → Git & GitHub using Device Flow; the app requests `public_repo` and `read:user`. `read:user` reads the authenticated profile, while `public_repo` supports GitHub HTTPS authentication and My Repo's owned-public-repository listing, public-repository creation and supported metadata updates. My Repo does not request private-repository access or repository deletion with this grant. The token and account login are stored in this Mac's Keychain. Device Flow must be enabled in the GitHub OAuth App settings. For GitHub HTTPS remotes, the app temporarily prioritizes its Keychain credential over cached Git helpers; other hosts and SSH remotes retain their existing authentication, and no global Git configuration is changed. The embedded SwiftTerm terminal drawer remains excluded; the toolbar `T` action opens the active folder in Terminal.app through `/usr/bin/open`, passing the folder path as a separate argument.

RBWM/App/FeatureFlags.swift records the Core feature configuration. Directory enumeration, search, metadata retrieval and browser filtering/sorting run as background or cancellable work. Direct-folder enumeration emits bounded batches with awaited main-actor callbacks; the active tab publishes the first batch immediately and coalesces subsequent snapshots while loading continues. The final tab model and sorted presentation remain complete snapshots, so very large folders still require memory proportional to their item count. Thumbnails use a bounded cache and cancellation. Filtering precomputes calendar boundaries per listing, and Git-status sorting precomputes each row's rank before sorting.

## Requirements

- macOS 27.0 or later.
- An Xcode release with a macOS SDK that supports deployment to macOS 27.0, plus command-line build tools.
- XcodeGen, SwiftLint, ShellCheck and Node.js 20+ with npm.

Install the tools with Homebrew:

~~~sh
brew install xcodegen swiftlint shellcheck node
~~~

## Build and test

From the project root:

~~~sh
./scripts/setup_local_signing.sh
./scripts/ci.sh
~~~

The checked-in Shiki bundle runs offline in the app. The CI script runs `npm ci` and `npm run test:diff-highlighter` before regenerating the Xcode project, validating the plist and shell scripts, running ShellCheck and strict SwiftLint, enabling code coverage, and building/testing the shared RBWM scheme (unit and UI tests). Set RESULT_BUNDLE=/path/to/results.xcresult to preserve an Xcode result bundle.

After changing `scripts/build-diff-highlighter.js`, run `npm ci && npm run build:diff-highlighter` to regenerate the checked-in bundle, then `npm run test:diff-highlighter` for a focused token and added/removed-line rendering check.



The GitHub Actions workflow runs the same build and test on Xcode 27 on macOS 27 Apple Silicon for pushes to `main`, `further_development`, `alfa` and `1000`, and pull requests targeting `main` or `1000`. CI uses a pinned Node.js toolchain and disables code signing on hosted runners; local builds retain the configured development signing identity. The 10,000/50,000-file performance job is opt-in through a manual workflow dispatch (run_performance=true):

~~~sh
./scripts/benchmark.sh
~~~

The tests skip performance measurements unless RBWM_RUN_PERFORMANCE_TESTS=1 is present. The benchmark script sets it and writes an .xcresult bundle.

Xcode products are placed under build/<Configuration>/; the Debug app is build/Debug/Rama File Browser.app. Project settings belong in project.yml; the generated .xcodeproj is not the source of truth. The Core app currently has no Swift package dependencies.

## Data and security model

Development builds use the persistent `Rama File Browser Local Development` code-signing identity installed in the login Keychain by `scripts/setup_local_signing.sh`. Release archives remain ad-hoc signed and are not notarized. The app has no App Store distribution configuration, App Sandbox or Hardened Runtime; it is not configured as a generally distributable signed product.

- Preferences and per-window sessions are stored in UserDefaults. Session schema v7 persists primary tab state, recently-closed tab snapshots, tab order, the secondary-pane snapshot and active pane; it accepts schema versions 1–7 and preserves unsupported or malformed payloads in a recovery-copy path rather than overwriting them.
- Recents, favorites and activity use versioned local JSON files under ~/Library/Application Support/RBWM. Persistence filenames are restricted to a single path component; the directory is set to owner-only `0700` and JSON files to owner-only `0600`. Legacy unwrapped JSON remains readable and is upgraded on save; corrupt or unsupported files are backed up before safe defaults are used.
- Comments are stored as versioned JSON under ~/Library/Application Support/RBWM/Comments, keyed by filesystem identity (device, inode and birth time) so same-volume folder renames and moves preserve them. Older path-keyed records migrate on first read. A private advisory lock under Application Support serializes cooperating RBWM processes; no comment or lock files are created in browsed folders. Legacy .rbwm-comments files are read for migration and are never deleted.
- Metadata inspection reads filesystem metadata only; it does not read document content.
- File content remains in its original location unless the user explicitly moves, copies, renames or sends it to the Bin.
- Activity history stores bounded action labels, paths and optional short details, not file contents or comment text. Legacy values are bounded on load as well. CSV export quotes fields and prefixes formula-like text to reduce spreadsheet formula injection; exported paths still reveal local filesystem information. It is local and can be cleared by the user.
- The optional GitHub OAuth token is stored in Keychain with device-only accessibility. `public_repo` supports GitHub HTTPS operations; `read:user` is used only to retrieve the account login for display. Remote operations remain explicit user actions.
- The app does not run background telemetry. Spotlight queries are local. Git Pull/Push can contact a selected repository's configured remote only when explicitly invoked.

The toolbar and folder context-menu Terminal actions open Terminal.app at the active or selected folder; the embedded SwiftTerm shell remains disabled in Core. Custom Quick Actions execute with the current macOS user's permissions and must be user-authored and trusted. Selected paths are passed through RBWM_SELECTED_PATHS (newline-delimited convenience form) and RBWM_SELECTED_PATHS_JSON (JSON array), never interpolated into the command string.

## Important behavior and current boundaries

- The embedded terminal drawer remains intentionally unavailable in Core. The top-toolbar `T` action and folder context menus open Terminal.app externally at the selected folder. Git status and the Git panel are enabled in Core; the configured executable path takes priority over auto-detection.
- Batch rename validates every target before mutation, stages items through unique temporary names to support swaps, and attempts rollback on failure. Associated comments are migrated as one locked transaction and participate in undo.
- Compression is staged under a unique temporary name and finalized only after the archive tool succeeds; it does not overwrite a destination created during compression.
- Some metadata fields (notably access date, volume, inode and ownership) are filesystem-dependent and may be unavailable on network, removable, APFS snapshots or permission-restricted volumes.
- Comments are keyed by filesystem folder identity (device, inode and birth time) and item name in a private store on this Mac. Same-volume folder renames/moves preserve the key; cross-volume folder transfers relocate the private record as part of the move transaction and its undo/redo. Legacy canonical-path records migrate on first access, and legacy .rbwm-comments files remain read-only migration inputs. Comments do not sync or travel with Git.
- Global search uses macOS Spotlight (mdfind). A successful zero-result query remains empty; the app falls back to a local home-directory walk only when Spotlight cannot run or returns an error. Spotlight's `-interpret` behavior still needs manual validation on the target macOS installation.
- The design reference rbwm_file_browser_design.txt v1.1 and Coding Agent Brief v3 were referenced by original notes but were not included in the supplied project. Exact pixel-level design comparison therefore remains a manual task once those references are available.

## Keyboard shortcuts

RBWM supports Finder-style shortcuts for windows and tabs, file actions, navigation, and the available browser views. `⌘W` closes the active tab, or the window when it is the last tab; `⌥⌘W` closes all visible windows. `⌘Y` and Space open Quick Look for the selected item. `⌘1` through `⌘4` switch between Grid, List, Columns and Gallery.

Other supported shortcuts include `⌘N` new window, `⌘T` new tab, `⌘,` settings, `⌘O` open selection, `⌘I` Get Info, `⌘P` print, `⌘F` search, `⌘C`/`⌘X`/`⌘V` copy/cut/paste, `⌥⌘V` move clipboard items here, `⌘D` duplicate, `⌘⌫` move to Bin, `⇧⌘⌫` empty Trash after confirmation, `⇧⌘N` new folder, `⌃⌘N` create a folder containing the selected items, Return open the focused item, F2 rename, `⌘A` select all, and `⇧⌘.` toggle hidden files. Navigation includes `⌘↑` parent, `⌘↓` open selection, `⌘[`/`⌘]` back/forward, `⇧⌘G` Go to Folder, `⌘K` Connect to Server, `⇧⌘H` Home, and Finder's Desktop, Downloads, Documents, Applications, Utilities, iCloud Drive, Recents, Network and Computer shortcuts. `⌘R` shows the original of a selected macOS alias. View controls include `⌥⌘S` sidebar, `⌥⌘P` path bar, `⌘/` status bar, `⌘J` view options and `⌥⌘T` toolbar. Dual-pane controls are `⌃⌥D` toggle, `⌃⌥1` focus Primary and `⌃⌥2` focus Secondary.

The app retains Finder's native Undo/Redo commands. Finder color tags are not currently supported.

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


## alfa handoff expansion

The alfa implementation adds tracked-index caching and a keyboard-driven Git Quick Open palette, developer search operators, folder-size reporting, sparse large-text preview, bounded Git diff rendering, Git worktrees, per-file Git history/blame, read-only GitHub pull-request/check status, a read-only OpenSSH SFTP prototype, and validated ZIP inspection/extraction.

Search operators: `ext:swift`, `-ext:generated`, `path:Sources/**/*.swift`, and `-path:**/Build/**`. Plain text terms remain AND-matched. Quoted and escaped values are supported; regex is deliberately not.

The Info inspector exposes on-demand folder sizing, large text preview, tracked-file history/blame, and ZIP browsing. The Branches panel exposes worktree operations and an opt-in read-only GitHub PR/CI status card. Quick Open is `⌘⇧P`; Print remains `⌘P`.

See `TESTING.md`, `PERFORMANCE_PROFILING.md`, `ACCESSIBILITY_AUDIT.md`, and `REMOTE_STORAGE.md` for the new coverage and remaining macOS-only acceptance steps. New source code and tests are not represented as passing until the corresponding macOS 27 / Xcode 27 CI run finishes.
