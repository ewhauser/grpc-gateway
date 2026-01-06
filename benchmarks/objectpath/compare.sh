#!/bin/bash
# DEPRECATED: Use nogo_benchmark.sh instead for reproducible nogo benchmarks.
#
# This script modifies MODULE.bazel in-place which can leave the repository
# in a bad state if interrupted. The new nogo_benchmark.sh uses git branches
# for a cleaner comparison.
#
# See: ./nogo_benchmark.sh and ../../NOGO_BENCHMARKING.md
#
# ---
#
# Fully automated comparison of objectpath performance with and without the allocation patch.
#
# This script:
# 1. Runs benchmarks with the current (patched) configuration
# 2. Removes the patch from MODULE.bazel
# 3. Cleans bazel cache and Go module cache
# 4. Runs benchmarks without the patch (baseline)
# 5. Restores the patch
# 6. Generates comparison report using benchstat
#
# Usage:
#   ./compare.sh
#
# Output:
#   results/comparison_TIMESTAMP/
#     ├── baseline/     # Results without patch
#     ├── patched/      # Results with patch
#     └── report.txt    # benchstat comparison

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
MODULE_BAZEL="$REPO_ROOT/MODULE.bazel"

# Output directory
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
OUTPUT_DIR="$SCRIPT_DIR/results/comparison_$TIMESTAMP"
BASELINE_DIR="$OUTPUT_DIR/baseline"
PATCHED_DIR="$OUTPUT_DIR/patched"

mkdir -p "$BASELINE_DIR" "$PATCHED_DIR"

# Configuration
BENCH_COUNT=${BENCH_COUNT:-10}
BENCH_TIME=${BENCH_TIME:-1s}

echo "=============================================="
echo "objectpath Patch Comparison"
echo "=============================================="
echo "Repository:  $REPO_ROOT"
echo "Output:      $OUTPUT_DIR"
echo "Iterations:  $BENCH_COUNT"
echo ""

# Check if benchstat is available
if ! command -v benchstat &> /dev/null; then
    echo "Installing benchstat..."
    go install golang.org/x/perf/cmd/benchstat@latest
fi

# Patch configuration line in MODULE.bazel
PATCH_LINE='go_deps.module_override(
    patch_strip = 1,
    patches = \["//:third_party/x_tools/0001-objectpath-reduce-allocations.patch"\],
    path = "golang.org/x/tools",
)'

# Function to check if patch is applied
is_patch_applied() {
    grep -q "0001-objectpath-reduce-allocations.patch" "$MODULE_BAZEL"
}

# Function to remove the patch
remove_patch() {
    echo "Removing objectpath patch from MODULE.bazel..."
    # Use sed to remove the module_override block for x/tools
    sed -i.bak '/go_deps\.module_override(/,/path = "golang.org\/x\/tools",/d' "$MODULE_BAZEL"
    # Also remove the closing paren if it's on its own line
    sed -i.bak '/^)$/N;/^)\nuse_repo(/s/^)\n/\nuse_repo(/' "$MODULE_BAZEL" 2>/dev/null || true
}

# Function to restore the patch
restore_patch() {
    echo "Restoring objectpath patch to MODULE.bazel..."
    if [ -f "$MODULE_BAZEL.bak" ]; then
        mv "$MODULE_BAZEL.bak" "$MODULE_BAZEL"
    fi
}

# Function to clean caches
clean_caches() {
    echo "Cleaning bazel cache..."
    cd "$REPO_ROOT"
    bazel clean --expunge 2>/dev/null || true

    echo "Cleaning Go module cache for x/tools..."
    go clean -cache 2>/dev/null || true
}

# Function to run benchmarks
run_benchmarks() {
    local output_dir="$1"
    local label="$2"

    echo ""
    echo "Running $label benchmarks..."
    cd "$SCRIPT_DIR"

    # Run benchmarks
    go test -bench=. -benchmem -count="$BENCH_COUNT" -benchtime="$BENCH_TIME" 2>&1 | tee "$output_dir/bench.txt"

    # Generate profiles
    echo "Generating profiles..."
    go test -bench=BenchmarkEncoderFor_Repeated -cpuprofile="$output_dir/cpu.prof" -benchtime=5s -count=1 > /dev/null 2>&1 || true
    go test -bench=BenchmarkEncoderFor_Repeated -memprofile="$output_dir/mem.prof" -benchtime=5s -count=1 > /dev/null 2>&1 || true
}

# Trap to ensure we restore the patch on exit
cleanup() {
    if ! is_patch_applied; then
        echo ""
        echo "Restoring patch on exit..."
        restore_patch
    fi
    # Clean up backup file
    rm -f "$MODULE_BAZEL.bak"
}
trap cleanup EXIT

# ============================================
# Step 1: Run benchmarks WITH patch (current state)
# ============================================
echo ""
echo "=============================================="
echo "Step 1: Benchmarks WITH patch (patched)"
echo "=============================================="

if ! is_patch_applied; then
    echo "ERROR: Patch is not currently applied. Please ensure MODULE.bazel contains the patch."
    exit 1
fi

# Save the current MODULE.bazel
cp "$MODULE_BAZEL" "$MODULE_BAZEL.bak"

run_benchmarks "$PATCHED_DIR" "PATCHED"

# ============================================
# Step 2: Run benchmarks WITHOUT patch (baseline)
# ============================================
echo ""
echo "=============================================="
echo "Step 2: Benchmarks WITHOUT patch (baseline)"
echo "=============================================="

remove_patch
clean_caches
run_benchmarks "$BASELINE_DIR" "BASELINE"

# ============================================
# Step 3: Restore patch and generate report
# ============================================
echo ""
echo "=============================================="
echo "Step 3: Generate comparison report"
echo "=============================================="

restore_patch

# Generate benchstat comparison
echo ""
echo "Generating benchstat comparison..."
benchstat "$BASELINE_DIR/bench.txt" "$PATCHED_DIR/bench.txt" | tee "$OUTPUT_DIR/report.txt"

# ============================================
# Summary
# ============================================
echo ""
echo "=============================================="
echo "Comparison Complete"
echo "=============================================="
echo ""
echo "Results saved to: $OUTPUT_DIR"
echo ""
echo "Files:"
echo "  $OUTPUT_DIR/report.txt          - benchstat comparison"
echo "  $BASELINE_DIR/bench.txt         - baseline benchmark results"
echo "  $PATCHED_DIR/bench.txt          - patched benchmark results"
echo "  $BASELINE_DIR/cpu.prof          - baseline CPU profile"
echo "  $PATCHED_DIR/cpu.prof           - patched CPU profile"
echo ""
echo "To view profile comparison:"
echo "  go tool pprof -base $BASELINE_DIR/cpu.prof $PATCHED_DIR/cpu.prof"
echo ""
echo "To view memory profile comparison:"
echo "  go tool pprof -base $BASELINE_DIR/mem.prof $PATCHED_DIR/mem.prof"
