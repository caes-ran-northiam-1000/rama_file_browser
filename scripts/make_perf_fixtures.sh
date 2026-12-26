#!/usr/bin/env bash
# Generates 10,000- and 50,000-file folders for performance tests (brief §16).
# Output goes to perf-fixtures/ (git-ignored). Safe to re-run: existing folders are kept.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="perf-fixtures"

for n in 10000 50000; do
  dir="$OUT/files-$n"
  existing_count=0
  if [ -d "$dir" ]; then
    existing_count="$(find "$dir" -type f -print | wc -l | tr -d '[:space:]')"
  fi
  if [ "$existing_count" -eq "$n" ]; then
    echo "Skipping $dir (already has $n files)"
    continue
  fi
  if [ -d "$dir" ]; then
    rm -rf "$dir"
  fi
  mkdir -p "$dir"
  for i in $(seq 1 "$n"); do
    : > "$dir/file_$(printf '%06d' "$i").txt"
  done
  echo "Created $dir ($n files)"
done
