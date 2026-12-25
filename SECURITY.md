# Security and data integrity

Rama File Browser is a local macOS application. It has no remote application server or telemetry pipeline for ordinary browsing. It operates with the permissions of the signed-in macOS user; the current personal-use build is not App Sandbox restricted, hardened-runtime enabled, Developer ID signed or notarized.

## Local data

Preferences and window sessions are stored in UserDefaults. JSON stores are kept under ~/Library/Application Support/RBWM. The persistence service restricts store filenames to one path component, writes files atomically, sets the store directory to owner-only 0700 and data files to owner-only 0600, and keeps a .bak copy when stored data cannot be decoded or its schema is unsupported.

Optional content search is off by default. Local folder scopes read only allow-listed UTF-8 text files and enforce a 2 MiB read bound even if a file grows during the read. This processing remains local. Whole-Mac content search queries macOS Spotlight's existing text index; RBWM does not upload file contents to a remote service.

Comments are stored as versioned JSON under the private Application Support/RBWM/Comments directory, keyed by device, inode and birth time for the canonical folder. Advisory lock files live in a private Locks subdirectory and coordinate cooperating RBWM processes; they do not lock out unrelated applications or malicious writers. Legacy .rbwm-comments files inside browsed folders can be read for migration and are not deleted. New writes do not create files in browsed folders.

Activity history is local and bounded to 500 entries. It stores action labels, timestamps, optional paths and short details, not file contents or comment text. Exports intentionally include path metadata. CSV cells are quoted and formula-like values are prefixed to reduce spreadsheet formula injection; users should still treat exported files as sensitive.

## Filesystem operations

- File creation uses exclusive creation. Name collisions are rejected rather than intentionally overwritten.
- Folder transfers resolve symlink paths before checking whether a folder is being placed inside itself.
- Cross-volume moves copy first and then send the original to the macOS Bin; if the Bin step fails, both copies are preserved and the operation reports that state.
- Batch rename stages source names and attempts rollback if finalization fails.
- Archive creation writes to a unique staging path and only publishes the final archive after the archive tool succeeds.
- File deletion initiated by the browser uses the macOS Bin; the browser has no permanent-delete action.

Filesystem state can change between validation and mutation. Foundation APIs and advisory locks cannot eliminate races with unrelated processes. RBWM reports operation failures rather than promising transactional guarantees the filesystem does not provide.

## Executable integrations

The toolbar's external Terminal action invokes /usr/bin/open with Terminal and the active folder path as separate arguments. It does not construct a shell command. The embedded SwiftTerm terminal is disabled in Core.

Custom Quick Actions are different: they are user-authored shell commands executed with the current user's permissions. Only add commands you wrote or fully trust. A malicious command can read or modify any file that the current account can access.

## Distribution

The current archive is for personal use, ad-hoc signed and not notarized. It is not a generally distributable or enterprise-managed security configuration. Revisit signing, notarization, sandboxing, hardened runtime and entitlements before distributing the application outside the intended personal-use environment.
