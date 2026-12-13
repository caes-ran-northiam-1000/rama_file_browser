#!/usr/bin/env bash
# Regenerate, build, test (warnings as errors for RBWM targets) and lint.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: XcodeGen is required (brew install xcodegen)" >&2
  exit 1
fi
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "error: xcodebuild is required; run this script on macOS with Xcode installed" >&2
  exit 1
fi
if ! command -v swiftlint >/dev/null 2>&1; then
  echo "error: SwiftLint is required (brew install swiftlint)" >&2
  exit 1
fi

xcodegen generate
swiftlint lint --strict
xcodebuild \
  -project RBWM.xcodeproj \
  -scheme RBWM \
  -destination 'platform=macOS' \
  build test

# Retire the old product name after the replacement has built and passed tests.
if [ -d "build/Debug/RBWM.app" ]; then
  rm -rf "build/Debug/RBWM.app"
fi
