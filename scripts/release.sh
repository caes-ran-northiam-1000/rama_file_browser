#!/usr/bin/env bash
# Build a personal-use macOS archive. The artifact is ad-hoc signed and not notarized.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:?Usage: scripts/release.sh v1.0.0}"
VERSION="${TAG#v}"

if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: release tags must use vMAJOR.MINOR.PATCH (for example v1.0.0)" >&2
  exit 1
fi
MARKETING_VERSION="$(awk '/MARKETING_VERSION:/ { gsub(/"/, "", $2); print $2; exit }' project.yml)"

if [[ "$VERSION" != "$MARKETING_VERSION" ]]; then
  echo "error: tag $TAG does not match MARKETING_VERSION $MARKETING_VERSION" >&2
  exit 1
fi

for tool in xcodegen xcodebuild swiftlint shellcheck plutil ditto shasum; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "error: $tool is required" >&2
    exit 1
  }
done

OUT="${RELEASE_OUTPUT_DIR:-$PWD/dist}"
mkdir -p "$OUT"
RESULT_BUNDLE="$OUT/RBWM-$TAG-Verification.xcresult" ./scripts/ci.sh

ARCHIVE_PATH="$OUT/RBWM-$TAG.xcarchive"
rm -rf "$ARCHIVE_PATH"
xcodebuild \
  -project RBWM.xcodeproj \
  -scheme RBWM \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -archivePath "$ARCHIVE_PATH" \
  archive \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="-"

APP_PATH="$ARCHIVE_PATH/Products/Applications/Rama File Browser.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "error: expected archived application not found: $APP_PATH" >&2
  exit 1
fi

ZIP_PATH="$OUT/Rama-File-Browser-$TAG-macOS.zip"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"
shasum -a 256 "$ZIP_PATH" > "$ZIP_PATH.sha256"

cat > "$OUT/RELEASE-NOTES.md" <<NOTES
# Rama File Browser $TAG

- Minimum supported OS: macOS 26.0.
- Build version: $VERSION.
- Distribution: personal-use archive, ad-hoc signed, not notarized, and not App Store signed.
- Install by extracting the ZIP and moving Rama File Browser.app to Applications.
- macOS Gatekeeper may require the user to explicitly approve opening an app that is not notarized.

This archive is not intended for managed, enterprise, or general public distribution.
NOTES

cat > "$OUT/BUILD-METADATA.txt" <<META
Tag: $TAG
Version: $VERSION
Commit: $(git rev-parse HEAD)
Built UTC: $(date -u +"%Y-%m-%dT%H:%M:%SZ")
Signing: ad-hoc
Notarization: none
Minimum macOS: 26.0
META

echo "Release archive: $ARCHIVE_PATH"
echo "Application ZIP: $ZIP_PATH"
echo "SHA-256: $ZIP_PATH.sha256"
