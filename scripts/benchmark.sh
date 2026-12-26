#!/usr/bin/env bash
# Opt-in 10k/50k directory-listing and sort benchmarks.
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in xcodegen xcodebuild swiftlint shellcheck plutil; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "error: $tool is required" >&2
    exit 1
  }
done

./scripts/make_perf_fixtures.sh
xcodegen generate
plutil -lint RBWM/Resources/Info.plist RBWM/Resources/RBWM.entitlements
for script in scripts/*.sh; do bash -n "$script"; done
shellcheck scripts/*.sh
if [ "${RBWM_SKIP_SWIFTLINT:-0}" = "1" ]; then
  echo "Skipping SwiftLint for this benchmark run (RBWM_SKIP_SWIFTLINT=1)"
else
  swiftlint lint --strict
fi

OUT="${BENCHMARK_OUTPUT_DIR:-$PWD/build/benchmarks}"
mkdir -p "$OUT"
RESULT_BUNDLE="${RESULT_BUNDLE:-$OUT/RBWM-Performance.xcresult}"
rm -rf "$RESULT_BUNDLE"

xcodebuild \
  -project RBWM.xcodeproj \
  -scheme RBWMPerformance \
  -destination "platform=macOS" \
  -only-testing:RBWMTests/FilePerformanceTests \
  -resultBundlePath "$RESULT_BUNDLE" \
  test

echo "Performance result bundle: $RESULT_BUNDLE"
