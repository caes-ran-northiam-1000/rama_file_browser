# Decisions

Format: Dxx: title. Context. Decision. Consequences.

D1  Distribution: personal use on the owner's Mac only. No App Store, no notarization. Ad-hoc/local signing. Hardened Runtime OFF. App Sandbox OFF for the current direct-filesystem and trusted user-authored Quick Action model; Git status and the Git panel are enabled in Core, while the embedded terminal remains disabled. Revisit signing, sandbox and entitlements before distribution changes.
D2  Title bar: standard and visible, not hidden. Confirm visually against the v1.1 design reference when supplied.
D3  Git indicator: pill at the trailing end of the tab bar (branch, ahead/behind, state dot), shown only inside a repository.
D4  Keyboard shortcuts are centralized in ShortcutRegistry. Tests assert that no combinations collide. Menu items consume the same registry values.
D5  Grid uses separate Folders and Files sections.
D6  Card size presets 1.0x / 1.5x / 2.0x. Corner presets 8 / 12 / 16 / 20; folders are +4 pt.
D8  Comments are local to this Mac in private Application Support JSON, keyed by filesystem folder identity and item name. Item renames/batch renames migrate keys and are undo-aware. Same-volume renames/moves preserve the comments key through device/inode/birth-time identity; cross-volume folder transfers relocate the private record as part of the undoable transfer transaction. Older canonical-path records migrate on first access. Comments are not synced or shared through Git. Legacy .rbwm-comments files are read for migration only and are never deleted.
D9  Toolbar glyphs are sidebar toggle, View Options and Settings. SF Symbols: sidebar.left, slider.horizontal.3, gearshape.
D10 NAVIGATION is a collapsible sidebar header row.
D12 Text scaling is an in-app Text Size preference, applied through the rbwmTextScale environment value.
D13 Natural-language search is a distinct Search action and uses Spotlight mdfind -interpret; regular Cmd-F follows the persisted Inline/External Search Mode preference.
D14  The embedded SwiftTerm PTY drawer is excluded from Core. A separate top-toolbar action opens Terminal.app at the active folder through `/usr/bin/open` with the folder path passed as a distinct argument; no shell command or automatic `cd` is constructed. Embedded PTY sessions, if reintroduced in a Developer Edition, need their own lifecycle decision.
D15 Comments are oldest first. Edit and Delete are available only for comments authored by the current local user. Replies are one level deep.
D16 Historical Developer Edition dependency: SwiftTerm 1.19.0. SwiftTerm is not an active Core target dependency; terminal source is retained but excluded. SwiftLint is a development tool, not a runtime dependency.
D17 Git binary lookup: an explicit Settings override takes priority; otherwise use Xcode developer directory, /opt/homebrew/bin/git, /usr/local/bin/git, then /usr/bin/git.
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
D29 Minimum deployment target is macOS 27.0 in XcodeGen and LSMinimumSystemVersion. Hosted verification uses Xcode 27 on macOS 27; deployment target is a minimum, not a maximum-version gate.
D30 Custom Quick Actions are user-authored shell commands run through /bin/zsh -lc with the user's macOS permissions. Selected paths are supplied in RBWM_SELECTED_PATHS (newline-delimited) and RBWM_SELECTED_PATHS_JSON (JSON array), not string-interpolated into the command. The UI warns users to add only trusted commands.
D31 Finder file Services and URL opening forward file URLs to the active RBWM window.
D33 The Get Info metadata service reads Foundation resource values and file attributes without reading document content. Unsupported metadata is unavailable rather than inferred.
D34 Dual-pane browsing is supported with explicit primary/secondary pane ownership, independent navigation and view state, a single active-pane focus source, and persisted secondary snapshots. Do not introduce a competing pane-selection or session-state model.
D35 Activity history retains at most 500 local events, with action text capped at 512 characters, paths at 4,096 and details at 2,048, including legacy data loaded from disk. It stores category, timestamp, short action text and optional path/detail, never file contents or comment text. CSV export quotes and neutralizes formula-like values; exported local paths are sensitive metadata. Clearing requires confirmation.
D36 CI targets macOS 27 Apple Silicon using Xcode 27. It runs strict SwiftLint and Xcode unit/UI tests and preserves result bundles; performance measurements remain opt-in.
D37 Performance tests are opt-in and use generated 10k/50k directory fixtures plus sorting metrics. They record results but do not enforce timing thresholds until stable baselines exist.
D38 Release automation creates a draft personal-use release only. Artifacts are ad-hoc signed, unnotarized ZIPs with SHA-256 checksums; the workflow does not enable public or enterprise distribution.

D39 Open folder in Terminal is a direct toolbar action. It launches macOS Terminal at the active tab's resolved folder using `/usr/bin/open` with separate arguments; it does not invoke a shell or interpolate paths into a command string.


## D40 — Profile before replacing the directory enumerator

The existing enumerator requests the resource keys read by FileItem and streams cancellable batches. Low-level enumeration or virtualized presentation changes require Instruments evidence plus same-machine A/B and behavior-equivalence tests. Preserve tab snapshots, sort/filter semantics, selection and scroll stability until proven safe.

## D41 — SFTP starts read-only and delegates authentication

The first remote provider uses the system OpenSSH SFTP client and existing ssh_config/agent/Keychain configuration. It exposes listing, metadata, pagination and cancellation only. RBWM does not collect or persist remote passwords/private keys; remote mutations and S3 are not included.

## D42 — GitHub status stays least-privilege and read-only

The opt-in PR/check panel uses the existing Keychain credential, reads open PR/check-run state and does not request new OAuth scopes or mutate GitHub resources. Existing public_repo/read:user permissions may not authorize private repositories; the app reports denial rather than escalating automatically.

## D43 — ZIP extraction uses validated staging

Classic single-disk ZIP entries are inspected before extraction. ZIP64, encrypted items, traversal/absolute paths, symlinks, special files, path collisions and excessive expansion are rejected. Extraction targets a new destination through private staging and never overwrites.

## D44 — Folder size separates logical and allocated bytes

Logical size counts each file path. Allocated block estimates deduplicate hard links by device/inode. APFS clones may share physical extents, so this is not exclusive disk ownership. Symlinks are counted but never followed.

## D45 — Search syntax is small and non-regex

Plain text remains backward-compatible. Only ext:, -ext:, path:, and -path: are added, with quoted/escaped values and * / ** globs. Regex is explicitly unsupported.

## D46 — Personal-use release assumption remains unchanged

The current release stays ad-hoc signed and unnotarized for personal use. No Developer ID, notarization, sandbox or wider distribution scope is inferred by this implementation.


## D47 — External file drag-out uses AppKit's native dragging session

RBWM exposes a dedicated drag handle that creates one NSDraggingItem per selected file URL. This is intentionally separate from SwiftUI's in-app FileURLBatch so Finder and third-party targets receive the whole file list instead of only the Transferable URL proxy. External drags are copy-only; internal ordinary drops move through the safe operation queue, and Option-drops copy/duplicate.

## D48 — Search execution is shared across Inline and External presentation

Search Mode is a persisted presentation preference, not a separate search backend. Inline and External reuse SearchModel/SearchService; External remains the default for upgraded installations. Cmd-F, toolbar and Options-panel search entry points respect the preference.

## D49 — File commands yield to active text entry

Editable search, Quick Open, address and modal fields publish focus state. Global browser commands are disabled while those fields own focus; Return opens the focused item, F2 renames it, and Escape/arrow navigation are handled by the active browser/search surface. Filesystem mutations keep their durable undo descriptors; Favorites and pinned-item changes use state-checked native UndoManager inverses for the current session.
