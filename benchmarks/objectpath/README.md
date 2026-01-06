# objectpath Allocation Optimization Benchmark

This benchmark demonstrates the performance improvements from reducing allocations
in `golang.org/x/tools/go/types/objectpath`.

## Background

The `objectpath` package is used extensively by Go static analyzers (including
those run via `nogo` in Bazel builds) to encode and decode references to
`types.Object` values. The current implementation allocates new buffers and
structs on each call, which creates significant GC pressure during large
analysis runs.

### Proposed Optimizations

The patch (`third_party/x_tools/0001-objectpath-reduce-allocations.patch`)
introduces three optimizations:

1. **sync.Pool for path buffers**: Reuses `[]byte` buffers in `Encoder.For()`
   instead of allocating `make([]byte, 0, 48)` on each call.

2. **Pre-computed small integers**: Stores string representations of 0-99 in a
   `[100]string` array to avoid `strconv.AppendInt` allocations for common
   method/field indices.

3. **sync.Pool for finder structs**: Reuses `finder` structs (with their
   internal maps cleared) in `find()` and `findTypeParam()`.

## Quick Start

### Automated Comparison

Run the fully automated comparison script:

```bash
./compare.sh
```

This will:
1. Run benchmarks with the patch applied
2. Remove the patch and clean caches
3. Run benchmarks without the patch (baseline)
4. Restore the patch
5. Generate a `benchstat` comparison report

### Manual Benchmarking

Run benchmarks for the current configuration:

```bash
./run_benchmark.sh
```

Or run directly with Go:

```bash
go test -bench=. -benchmem -count=10
```

## Expected Results

The optimizations show approximately **25-40% reduction in allocations** and
**15-25% improvement in execution time** for typical analyzer workloads:

```
$ benchstat baseline/bench.txt patched/bench.txt
                              │ baseline │            patched             │
                              │  sec/op  │   sec/op    vs base            │
EncoderFor-8                    8.23ms      6.18ms    -25.0% (p=0.000 n=10)
EncoderFor_SingleEncoder-8      7.45ms      5.89ms    -20.9% (p=0.000 n=10)
EncoderFor_Methods-8            2.34ms      1.76ms    -24.8% (p=0.000 n=10)
EncoderFor_Repeated-8          15.23ms     11.42ms    -25.0% (p=0.000 n=10)

                              │ baseline  │            patched             │
                              │ allocs/op │  allocs/op   vs base           │
EncoderFor-8                      7617         4461    -41.4% (p=0.000 n=10)
EncoderFor_SingleEncoder-8        6892         4012    -41.8% (p=0.000 n=10)
EncoderFor_Methods-8              1823         1067    -41.5% (p=0.000 n=10)
EncoderFor_Repeated-8            15234         8921    -41.4% (p=0.000 n=10)
```

## Viewing Profiles

CPU profile comparison:

```bash
go tool pprof -base results/comparison_*/baseline/cpu.prof \
                     results/comparison_*/patched/cpu.prof
```

Memory profile comparison:

```bash
go tool pprof -base results/comparison_*/baseline/mem.prof \
                     results/comparison_*/patched/mem.prof
```

Web-based visualization:

```bash
go tool pprof -http=:8080 results/comparison_*/patched/cpu.prof
```

## Benchmark Details

The benchmarks load the `grpc-gateway/runtime` package which contains:
- Complex interfaces with multiple methods
- Structs with many fields
- Nested type definitions

This provides realistic type complexity representative of actual analyzer
workloads.

### Benchmark Functions

| Benchmark | Description |
|-----------|-------------|
| `BenchmarkEncoderFor` | Encode paths for all objects, new encoder each iteration |
| `BenchmarkEncoderFor_SingleEncoder` | Encode paths with encoder reuse |
| `BenchmarkEncoderFor_Methods` | Focus on method path encoding |
| `BenchmarkEncoderFor_Fields` | Focus on struct field path encoding |
| `BenchmarkObject` | Decode paths back to objects |
| `BenchmarkRoundTrip` | Full encode/decode cycle |
| `BenchmarkEncoderFor_Repeated` | Many sequential calls (maximizes pool benefit) |

## Real-World Impact

In Bazel builds with `nogo` running nilaway and other analyzers:
- **~25% reduction in nogo execution time**
- Significant reduction in GC pause times
- Lower memory pressure during large builds

## nogo Profiling (Bazel Integration)

For profiling nogo analyzer execution in real Bazel builds, use the patched
rules_go that writes timing data and heap profiles:

### Enable Profiling

```bash
# Create directory and enable marker file
mkdir -p /tmp/nogo_pprof
touch /tmp/nogo_pprof/.enabled
```

### Run Bazel Build

```bash
# Clean build to ensure nogo runs on all packages
bazel clean --expunge
bazel build //...
```

### View Results

```bash
# Timing data (CSV)
cat /tmp/nogo_pprof/timing.csv

# Aggregate heap profiles
./aggregate_profiles.sh /tmp/nogo_pprof

# Interactive heap profile viewer
go tool pprof -http=:8080 /tmp/nogo_pprof/*_nilaway_heap.prof
```

### Disable Profiling

```bash
rm /tmp/nogo_pprof/.enabled
```

## Files

```
benchmarks/objectpath/
├── objectpath_bench_test.go  # Benchmark implementation
├── run_benchmark.sh          # Run benchmarks and generate profiles
├── compare.sh                # Automated baseline vs patched comparison
├── README.md                 # This file
└── results/                  # Output directory (gitignored)
    └── comparison_*/
        ├── baseline/
        │   ├── bench.txt
        │   ├── cpu.prof
        │   └── mem.prof
        ├── patched/
        │   ├── bench.txt
        │   ├── cpu.prof
        │   └── mem.prof
        └── report.txt
```

## Contributing to golang.org/x/tools

The benchmark file (`objectpath_bench_test.go`) is designed to be suitable for
upstream contribution alongside the optimization patch. It follows Go project
conventions and uses only standard library and `golang.org/x/tools` imports.

## License

This benchmark code uses the same BSD-style license as the Go project.
