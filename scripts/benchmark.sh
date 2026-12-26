#!/usr/bin/env bash
# Repeatable three-pass macOS benchmark for large-folder operations.
set -euo pipefail
cd "$(dirname "$0")/.."

for tool in xcodegen xcodebuild swiftlint shellcheck plutil; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "error: $tool is required" >&2
    exit 1
  }
done

RUNS="${RBWM_BENCHMARK_RUNS:-3}"
if [[ ! "$RUNS" =~ ^[1-9][0-9]*$ ]] || (( RUNS > 10 )); then
  echo "error: RBWM_BENCHMARK_RUNS must be an integer from 1 through 10" >&2
  exit 1
fi

./scripts/make_perf_fixtures.sh
xcodegen generate
plutil -lint RBWM/Resources/Info.plist RBWM/Resources/RBWM.entitlements
for script in scripts/*.sh; do bash -n "$script"; done
shellcheck scripts/*.sh
if [[ "${RBWM_SKIP_SWIFTLINT:-0}" == "1" ]]; then
  echo "Skipping SwiftLint (RBWM_SKIP_SWIFTLINT=1)"
else
  swiftlint lint --strict
fi

OUT="${BENCHMARK_OUTPUT_DIR:-$PWD/build/benchmarks}"
mkdir -p "$OUT"
SUMMARY="$OUT/RBWM-benchmark-summary.md"
BASE_RESULT="${RESULT_BUNDLE:-$OUT/RBWM-performance.xcresult}"
{
  echo "# Rama File Browser benchmark"
  echo
  echo "- Revision: $(git rev-parse HEAD)"
  echo "- UTC start: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- Architecture: $(uname -m)"
  echo "- Benchmark passes: $RUNS"
  echo "- Cache: not flushed; pass 1 has uncontrolled cache state and later passes are expected to be warmer."
  echo "- Explicit per-test timing records and XCTest result bundles are retained."
  echo "- Storage information:"
  if command -v diskutil >/dev/null 2>&1; then
    diskutil info / | grep -E "Device Node|Solid State|Protocol|File System Personality" || true
  else
    echo "  unavailable"
  fi
  echo
} > "$SUMMARY"

for ((run = 1; run <= RUNS; run++)); do
  if [[ "$BASE_RESULT" == *.xcresult ]]; then
    RESULT="${BASE_RESULT%.xcresult}-run-$run.xcresult"
  else
    RESULT="$BASE_RESULT-run-$run.xcresult"
  fi
  LOG="$OUT/RBWM-performance-run-$run.log"
  rm -rf "$RESULT"
  STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Starting benchmark pass $run/$RUNS"
  XCODEBUILD_ARGS=(
    -project RBWM.xcodeproj
    -scheme RBWMPerformance
    -destination "platform=macOS"
    -only-testing:RBWMTests/FilePerformanceTests
    -resultBundlePath "$RESULT"
  )
  # Keep local benchmark signing unchanged; hosted CI has no developer certificate.
  if [[ "${CI:-}" == "true" ]]; then
    XCODEBUILD_ARGS+=( CODE_SIGNING_ALLOWED=NO )
  fi
  xcodebuild "${XCODEBUILD_ARGS[@]}" test 2>&1 | tee "$LOG"
  FINISHED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  {
    echo "## Pass $run"
    echo "- Started: $STARTED"
    echo "- Finished: $FINISHED"
    echo "- Result bundle: $(basename "$RESULT")"
    if grep -q 'RBWM_BENCHMARK_METRIC|' "$LOG"; then
      echo "- Measurements:"
      grep 'RBWM_BENCHMARK_METRIC|' "$LOG" | sed 's/.*RBWM_BENCHMARK_METRIC|//' | while IFS='|' read -r name seconds; do
        echo "  - $name: $seconds seconds"
      done
    else
      echo "- No explicit timing lines; inspect the xcresult and raw log."
    fi
    echo
  } >> "$SUMMARY"
done

{
  echo "- UTC finish: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "## Run-to-run timing spread"
} >> "$SUMMARY"

awk '
  index($0, "RBWM_BENCHMARK_METRIC|") {
    line = $0
    sub(/^.*RBWM_BENCHMARK_METRIC[|]/, "", line)
    split(line, fields, "|")
    name = fields[1]
    value = fields[2] + 0
    if (!(name in count) || value < minimum[name]) minimum[name] = value
    if (!(name in count) || value > maximum[name]) maximum[name] = value
    total[name] += value
    count[name]++
  }
  END {
    for (name in count) {
      printf "- %s: %d observations; min %.4fs, mean %.4fs, max %.4fs\n", name, count[name], minimum[name], total[name] / count[name], maximum[name]
    }
  }
' "$OUT"/RBWM-performance-run-*.log >> "$SUMMARY"

echo "Benchmark summary: $SUMMARY"
