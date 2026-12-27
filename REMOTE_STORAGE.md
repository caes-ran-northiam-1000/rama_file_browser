# Remote storage prototype

## Provider contract

RemoteStorageProvider is a read-only async contract for provider identity, paginated listing, metadata and cancellation. Results include remote path, entry kind and available size/permission metadata. Local file browsing continues to use the existing local access provider.

## SFTP prototype

SFTPReadOnlyProvider invokes the system OpenSSH sftp client in batch mode. It accepts an SSH config alias or user@host, rejects option-like hosts and traversal/newline paths, quotes remote paths, parses directory listings, sorts and paginates entries. Symlinks are represented as links and are not traversed.

Authentication is delegated to the user's existing OpenSSH configuration, agent and macOS Keychain integration. RBWM does not collect, save or log remote passwords or private keys. Normal ssh_config entries and UseKeychain/IdentityAgent settings remain user-managed.

The prototype is intentionally read-only. It has no upload, rename, delete, chmod or remote extraction operation. Unsupported server listing formats are reported rather than guessed. S3 is not included.

## In-app remote browser

Workspace Tools exposes the existing SFTP prototype through a dedicated Remote panel. It supports SSH host aliases or user@host values, directory navigation, parent navigation, refresh, local page loading, entry metadata inspection, cancellation and disconnect. Authentication remains in OpenSSH configuration and the user's agent. The panel is intentionally read-only: upload, download, rename and delete are not offered. Pagination slices the returned listing locally; the server listing is still retrieved as one SFTP command response.

## Tests and limitations

RemoteStorageProviderTests inject a command runner to test sorting, pagination, symlink classification and unsafe host/path rejection. They do not authenticate to a live server. Before team use, add live OpenSSH and non-OpenSSH integration tests for auth, disconnect, cancellation and server-specific listing format/permissions/mtime behavior.
