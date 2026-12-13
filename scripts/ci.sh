#!/usr/bin/env bash
# Regenerate, lint, build and run the native macOS unit/UI test suite.
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in xcodegen xcodebuild swiftlint; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    case "$tool" in
      xcodegen|swiftlint) echo "error: $tool is required (brew install xcodegen swiftlint)" >&2 ;;
      xcodebuild) echo "error: xcodebuild is required; run this script on macOS with Xcode installed" >&2 ;;
    esac
    exit 1
  fi
done

xcodegen generate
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

XCODEBUILD_ARGS+=( build test )
xcodebuild "${XCODEBUILD_ARGS[@]}"

# Retire the legacy product name only after the replacement has built and passed tests.
if [[ -d "build/Debug/RBWM.app" ]]; then
  rm -rf "build/Debug/RBWM.app"
fi
