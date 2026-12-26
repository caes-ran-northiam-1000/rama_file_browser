# Large-folder performance profiling

This protocol separates repeatable XCTest measurements from interactive profiling. Results are tied to the Mac, macOS/Xcode build, storage, fixture and cache condition.

## Reproducible benchmark passes

On macOS 26:

~~~sh
brew install xcodegen swiftlint shellcheck
RBWM_BENCHMARK_RUNS=3 ./scripts/benchmark.sh
~~~

The script generates 10k/50k fixtures, validates project/plist/scripts, runs strict lint, then executes three passes against the same fixture and runner. It preserves one .xcresult bundle and raw log per pass, explicit timing output and a min/mean/max summary.

Record revision, Mac model, macOS/Xcode/Swift versions, architecture, storage protocol/device, 10k/50k listing times, sort/filter/Git-sort timings and XCTest memory metrics. No timing budget is enforced until a stable reference Mac has produced repeated baselines.

**Cache caveat:** the script does not flush OS caches. Pass one has uncontrolled cache state; later passes are expected to be warmer. These are not controlled cold-cache results.

## Instruments workflow

Capture Time Profiler and Hangs traces for the exact revision/fixture:

1. Open a 50k folder; record time to first useful content, first snapshot publication, completion, peak resident memory and main-thread work.
2. Scroll continuously in Grid, List and Gallery; inspect row construction, sorting/filtering, thumbnail decode and main-thread stalls.
3. Rapidly switch between two large folders; confirm cancelled work cannot publish late results.
4. Switch between tabs with small/large snapshots; record UI hitches and retained memory.
5. Cancel a listing midway; inspect worker termination and release of temporary state.
6. Copy/unzip a large tree into a watched folder; count refreshes and compare event/debounce with adaptive fingerprint polling.

Inspect Foundation URL resource-value work, FileItem construction, SwiftUI body updates, FileSort.sorted, FilterSetFiltering.apply, Git sort lookup and thumbnail decode.

## Change gates

- Do not replace Foundation enumeration or add getattrlistbulk/Rust/other low-level filesystem code without a measured bottleneck and same-machine A/B result.
- FileSystemService currently requests the URL resource keys consumed by FileItem. Determine whether Foundation reuses enumerator-prefetched metadata before changing construction.
- The selected tab continues to hold a complete FileItem snapshot; each published presentation is a full sorted/filtered snapshot. Any incremental/virtualized model must preserve sort direction, folders-first semantics, Git rank, combined filters, selection, scroll anchor, view mode and cancellation.
- DirectoryWatcher already combines native directory events, a 200 ms debounce and volume-aware fingerprint polling (local/removable/non-local defaults). Compare FSEvents on target volumes before replacing the watcher.
- Report machine, fixtures, cache condition and spread. Do not conceal threshold misses.

## Results

| Revision | Mac/storage | macOS/Xcode | Scenario | Measurements/hot stacks | Result |
|---|---|---|---|---|---|
| | | | | | |

Instruments, actual cache control and target-volume watcher measurements require the user's macOS environment.
