# Personal-use release process

RBWM's current distribution decision is personal use on the owner's Mac (D1, D27). No App Store submission, Developer ID distribution, hardened runtime, sandbox or notarization is configured.

## Versioning

1. Update MARKETING_VERSION in project.yml.
2. Keep CURRENT_PROJECT_VERSION meaningful for the release if the build number changes.
3. Commit the version change on the release branch.
4. Create a tag exactly matching v<MARKETING_VERSION>, for example v1.0.0.

The release workflow rejects a tag whose version does not match MARKETING_VERSION.

## Automated pipeline

A pushed semantic version tag (`vMAJOR.MINOR.PATCH`) triggers .github/workflows/release.yml on macOS 27 with Xcode 27. The release script validates tag syntax and requires its version to match `MARKETING_VERSION`. It:

1. Generates the Xcode project, runs strict SwiftLint, builds and runs unit/UI tests.
2. Archives the app in Release configuration using ad-hoc signing.
3. Creates Rama-File-Browser-vX.Y.Z-macOS.zip and a SHA-256 checksum.
4. Creates a **draft** GitHub release with the archive, checksum and build metadata for manual review.

The CI workflow runs on pushes to `main`, pull requests targeting `main`, and manual dispatch. Its performance job creates the 10k/50k fixtures and records directory-listing, ordinary/Git-status sorting and combined filtering measurements. Checkout and artifact-upload actions are pinned to immutable commit SHAs.

## Local commands

~~~sh
brew install xcodegen swiftlint shellcheck
./scripts/ci.sh
./scripts/benchmark.sh
~~~

To reproduce the archive locally, on macOS:

~~~sh
scripts/release.sh v1.0.0
~~~

The tag must match the current MARKETING_VERSION.

## Signing and Gatekeeper

The resulting app is ad-hoc signed, not Developer ID signed and not notarized. It is intended only for the personal-use scenario in D1. macOS may block or warn when opening an app extracted from a downloaded ZIP; the user may have to approve it explicitly in Privacy & Security or use Finder's Open command. Do not present this build as suitable for public, enterprise-managed or App Store distribution.

Any change to the distribution audience requires a separate signing, sandbox, hardened-runtime, entitlement, privacy and notarization design before publishing.
