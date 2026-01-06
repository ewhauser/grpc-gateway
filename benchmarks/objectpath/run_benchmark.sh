#!/bin/bash
# Run objectpath benchmarks and generate profiles.
#
# Usage:
#   ./run_benchmark.sh [output_dir]
#
# This script runs the objectpath benchmarks with statistical significance
# and generates CPU and memory profiles for detailed analysis.

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# Configuration
BENCH_COUNT=${BENCH_COUNT:-10}
BENCH_TIME=${BENCH_TIME:-1s}
OUTPUT_DIR="${1:-results/$(date +%Y%m%d_%H%M%S)}"

mkdir -p "$OUTPUT_DIR"

echo "=============================================="
echo "objectpath Benchmark Suite"
echo "=============================================="
echo "Output directory: $OUTPUT_DIR"
echo "Benchmark count:  $BENCH_COUNT (for statistical significance)"
echo "Benchmark time:   $BENCH_TIME"
echo ""

# Ensure benchstat is available
if ! command -v benchstat &> /dev/null; then
    echo "Installing benchstat..."
    go install golang.org/x/perf/cmd/benchstat@latest
fi

# Run benchmarks with allocation reporting
echo "Running benchmarks ($BENCH_COUNT iterations)..."
go test -bench=. -benchmem -count="$BENCH_COUNT" -benchtime="$BENCH_TIME" 2>&1 | tee "$OUTPUT_DIR/bench.txt"

# Generate CPU profile
echo ""
echo "Generating CPU profile..."
go test -bench=BenchmarkEncoderFor_Repeated -cpuprofile="$OUTPUT_DIR/cpu.prof" -benchtime=5s -count=1 > /dev/null 2>&1

# Generate memory profile
echo "Generating memory profile..."
go test -bench=BenchmarkEncoderFor_Repeated -memprofile="$OUTPUT_DIR/mem.prof" -benchtime=5s -count=1 > /dev/null 2>&1

# Generate allocation profile
echo "Generating allocation profile..."
go test -bench=BenchmarkEncoderFor_Repeated -memprofile="$OUTPUT_DIR/alloc.prof" -memprofilerate=1 -benchtime=5s -count=1 > /dev/null 2>&1

echo ""
echo "=============================================="
echo "Results Summary"
echo "=============================================="
echo ""

# Show benchmark statistics
echo "Benchmark Statistics:"
benchstat "$OUTPUT_DIR/bench.txt"

echo ""
echo "=============================================="
echo "Output Files"
echo "=============================================="
echo "  Benchmark results: $OUTPUT_DIR/bench.txt"
echo "  CPU profile:       $OUTPUT_DIR/cpu.prof"
echo "  Memory profile:    $OUTPUT_DIR/mem.prof"
echo "  Allocation profile: $OUTPUT_DIR/alloc.prof"
echo ""
echo "To view profiles:"
echo "  go tool pprof -http=:8080 $OUTPUT_DIR/cpu.prof"
echo "  go tool pprof -http=:8081 $OUTPUT_DIR/mem.prof"
echo ""
echo "To compare with another run:"
echo "  benchstat other/bench.txt $OUTPUT_DIR/bench.txt"
echo "  go tool pprof -base other/cpu.prof $OUTPUT_DIR/cpu.prof"
