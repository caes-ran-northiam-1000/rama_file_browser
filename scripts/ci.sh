#!/usr/bin/env bash
# Regenerate, lint, build and run the native macOS unit/UI test suite.
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in xcodegen xcodebuild swiftlint shellcheck plutil node npm; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    case "$tool" in
      xcodegen|swiftlint|shellcheck) echo "error: $tool is required (brew install xcodegen swiftlint shellcheck)" >&2 ;;
      plutil) echo "error: plutil is required; run this script on macOS" >&2 ;;
      xcodebuild) echo "error: xcodebuild is required; run this script on macOS with Xcode installed" >&2 ;;
      node|npm) echo "error: Node.js 20+ and npm are required for the diff highlighter tests" >&2 ;;
    esac
    exit 1
  fi
done

npm ci --no-audit --no-fund
npm run test:diff-highlighter
xcodegen generate
plutil -lint RBWM/Resources/Info.plist RBWM/Resources/RBWM.entitlements
for script in scripts/*.sh; do bash -n "$script"; done
shellcheck scripts/*.sh
swiftlint lint --strict

XCODEBUILD_ARGS=(
  -project RBWM.xcodeproj
  -scheme RBWM
  -destination "platform=macOS"
  -enableCodeCoverage YES
)

if [[ -n "${RESULT_BUNDLE:-}" ]]; then
  rm -rf "$RESULT_BUNDLE"
  mkdir -p "$(dirname "$RESULT_BUNDLE")"
  XCODEBUILD_ARGS+=( -resultBundlePath "$RESULT_BUNDLE" )
fi

# The project intentionally keeps a named manual signing identity for local development.
# Hosted CI has no developer certificate, so disable signing only in CI; local builds
# continue to use the configured development identity without any project-setting change.
if [[ "${CI:-}" == "true" ]]; then
  XCODEBUILD_ARGS+=( CODE_SIGNING_ALLOWED=NO )
fi

XCODEBUILD_ARGS+=( build test )
xcodebuild "${XCODEBUILD_ARGS[@]}"

# Retire the legacy product name only after the replacement has built and passed tests.
if [[ -d "build/Debug/RBWM.app" ]]; then
  rm -rf "build/Debug/RBWM.app"
fi
