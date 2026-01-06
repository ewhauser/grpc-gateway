# nogo Benchmark: objectpath Allocations Optimization

This document describes how to benchmark the performance impact of the
`golang.org/x/tools/go/types/objectpath` allocations optimization patch.

## Background

The `objectpath` package is used extensively by Go static analyzers (including
those run via `nogo` in Bazel builds) to encode and decode references to
`types.Object` values. The optimization patch introduces three improvements:

1. **sync.Pool for path buffers** - Reuses `[]byte` buffers instead of allocating on each call
2. **Pre-computed small integers** - Avoids `strconv.AppendInt` for indices 0-99
3. **sync.Pool for finder structs** - Reuses finder structs with cleared internal maps

These optimizations reduce GC pressure and improve build times for projects
using nogo with analyzers like `nilaway`.

## Quick Start

```bash
# Run the benchmark comparison
./benchmarks/objectpath/nogo_benchmark.sh
```

This will:
1. Check out the baseline branch (without patch)
2. Run Bazel builds and collect timing
3. Check out the patched branch (with patch)
4. Run Bazel builds and collect timing
5. Display comparison results

## Prerequisites

- **Bazel** - Build system (tested with Bazel 7.x)
- **Git** - For switching between benchmark branches
- **bc** - For percentage calculations (usually pre-installed)

## Benchmark Branches

The benchmarks use two git branches:

| Branch | Description |
|--------|-------------|
| `nogo-benchmark-baseline` | Without objectpath allocations patch |
| `nogo-benchmark-patched` | With objectpath allocations patch |

Both branches contain identical benchmark infrastructure; only the
`go_deps.module_override` for `golang.org/x/tools` differs.

## Running Benchmarks

### Basic Usage

```bash
# Default: 3 iterations per branch
./benchmarks/objectpath/nogo_benchmark.sh

# Custom iteration count for more statistical significance
./benchmarks/objectpath/nogo_benchmark.sh 5
```

### What Gets Built

The benchmark builds a subset of packages to keep run times reasonable:
- `//utilities/...`
- `//internal/...`

Each iteration takes approximately 20-30 seconds.

### Output

Results are saved to `benchmarks/objectpath/results/nogo_comparison_TIMESTAMP/`:

```
results/nogo_comparison_20240106_143052/
├── baseline.csv    # Timing data for baseline runs
├── patched.csv     # Timing data for patched runs
├── summary.txt     # Human-readable summary
└── *.log           # Build logs for each run
```

## Expected Results

On typical hardware, you should see approximately **10-20% improvement** in
nogo build times:

```
==============================================
RESULTS
==============================================

  Baseline (no patch):  28035ms
  Patched:              23899ms
  ----------------------------------------
  Difference:           4136ms
  Improvement:          14.7%
```

Results may vary based on:
- Hardware (CPU, disk speed)
- Number of packages analyzed
- Complexity of analyzed code
- Other system load

## Advanced Usage

### Manual Branch Testing

If you want to test manually without the script:

```bash
# Test baseline
git checkout nogo-benchmark-baseline
bazel clean --expunge
time bazel build //utilities/... //internal/...

# Test patched
git checkout nogo-benchmark-patched
bazel clean --expunge
time bazel build //utilities/... //internal/...
```

### Profiling with pprof

The patched rules_go includes heap profiling support:

```bash
# Enable profiling
mkdir -p /tmp/nogo_pprof
touch /tmp/nogo_pprof/.enabled

# Run build
bazel clean --expunge
bazel build //utilities/... //internal/...

# View timing data
cat /tmp/nogo_pprof/timing.csv

# Aggregate and view heap profiles
./benchmarks/objectpath/aggregate_profiles.sh
go tool pprof -http=:8080 benchmarks/objectpath/results/nogo_profiles_*/all_heap_merged.prof

# Disable profiling
rm /tmp/nogo_pprof/.enabled
```

## Troubleshooting

### Branch not found

```
[ERROR] Branch 'nogo-benchmark-baseline' not found
```

Ensure the benchmark branches exist. Fetch from remote if needed:
```bash
git fetch origin nogo-benchmark-baseline:nogo-benchmark-baseline
git fetch origin nogo-benchmark-patched:nogo-benchmark-patched
```

### Build failures

nogo may report errors from analyzers (e.g., nilaway findings). This is
expected - the benchmark measures build time, not whether the build succeeds.
The timing is still valid.

### Inconsistent results

If results vary significantly between runs:
- Increase iteration count: `./nogo_benchmark.sh 10`
- Close other applications to reduce system load
- Ensure no background Bazel processes are running

### Stash conflicts

If the script fails to restore your working directory:
```bash
git stash list                    # Find your stash
git stash pop stash@{0}          # Restore manually
```

## Files

| File | Description |
|------|-------------|
| `benchmarks/objectpath/nogo_benchmark.sh` | Main benchmark script |
| `benchmarks/objectpath/aggregate_profiles.sh` | Merge pprof profiles |
| `benchmarks/objectpath/run_benchmark.sh` | Standalone Go benchmarks |
| `third_party/x_tools/0001-objectpath-reduce-allocations.patch` | The optimization patch |
| `third_party/rules_go/0002-add-nogo-pprof-profiling.patch` | Profiling support |

## Contributing

To upstream this optimization to `golang.org/x/tools`, see the standalone
benchmark in `benchmarks/objectpath/objectpath_bench_test.go` which is designed
to be compatible with the Go project's testing conventions.
