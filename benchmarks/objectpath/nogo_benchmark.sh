#!/bin/bash
# Fully reproducible nogo benchmark comparison using git branches.
#
# This script compares nogo analyzer performance between:
# - nogo-benchmark-baseline: Without objectpath allocations patch
# - nogo-benchmark-patched: With objectpath allocations patch
#
# Uses pprof timing data (not wall time) for accurate measurement that
# excludes Bazel download/cache operations.
#
# Usage:
#   ./nogo_benchmark.sh [iterations]
#
# Arguments:
#   iterations  Number of build iterations per branch (default: 3)
#
# Prerequisites:
#   - Both benchmark branches must exist (either locally or on remote)
#   - Bazel must be installed
#   - No uncommitted changes that conflict with branch switching

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Configuration
ITERATIONS="${1:-3}"
BASELINE_BRANCH="nogo-benchmark-baseline"
PATCHED_BRANCH="nogo-benchmark-patched"
BUILD_TARGETS="//utilities/... //internal/..."
PPROF_DIR="/tmp/nogo_pprof"

# Output directory
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
OUTPUT_DIR="$SCRIPT_DIR/results/nogo_comparison_$TIMESTAMP"
mkdir -p "$OUTPUT_DIR"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Save current git state
save_git_state() {
    ORIGINAL_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "detached")
    ORIGINAL_COMMIT=$(git rev-parse HEAD)

    # Check for uncommitted changes
    if ! git diff --quiet || ! git diff --cached --quiet; then
        log_info "Stashing uncommitted changes..."
        git stash push -m "nogo_benchmark_$TIMESTAMP" --include-untracked
        STASHED=true
    else
        STASHED=false
    fi
}

# Restore git state
restore_git_state() {
    log_info "Restoring git state..."

    if [ "$ORIGINAL_BRANCH" = "detached" ]; then
        git checkout "$ORIGINAL_COMMIT" 2>/dev/null || true
    else
        git checkout "$ORIGINAL_BRANCH" 2>/dev/null || true
    fi

    if [ "$STASHED" = true ]; then
        log_info "Restoring stashed changes..."
        git stash pop 2>/dev/null || log_warning "Could not restore stash automatically"
    fi
}

# Trap to ensure we restore git state on exit
cleanup() {
    local exit_code=$?
    # Disable profiling
    rm -f "$PPROF_DIR/.enabled" 2>/dev/null || true

    if [ $exit_code -ne 0 ]; then
        log_error "Script failed, restoring git state..."
    fi
    restore_git_state
    exit $exit_code
}
trap cleanup EXIT

# Check if branch exists (locally or remotely)
branch_exists() {
    local branch="$1"
    git rev-parse --verify "$branch" &>/dev/null || \
    git rev-parse --verify "origin/$branch" &>/dev/null || \
    git rev-parse --verify "fork/$branch" &>/dev/null
}

# Enable pprof profiling
enable_profiling() {
    rm -rf "$PPROF_DIR"
    mkdir -p "$PPROF_DIR"
    touch "$PPROF_DIR/.enabled"
}

# Get total analyzer time from timing.csv (in milliseconds)
get_analyzer_time() {
    if [ -f "$PPROF_DIR/timing.csv" ]; then
        # Sum all duration_ns values and convert to ms
        awk -F, 'NR>1 {sum += $3} END {printf "%.0f", sum/1000000}' "$PPROF_DIR/timing.csv"
    else
        echo "0"
    fi
}

# Run a single build and return analyzer time in milliseconds
run_build() {
    local branch="$1"
    local iteration="$2"

    # Enable profiling and clean
    enable_profiling
    bazel clean &>/dev/null

    # Run the build (allow failures from nogo errors)
    bazel build $BUILD_TARGETS 2>&1 | grep -E "(Elapsed time|ERROR:.*nogo)" > "$OUTPUT_DIR/${branch}_run${iteration}.log" || true

    # Get analyzer time from pprof data
    local analyzer_time=$(get_analyzer_time)

    # Save timing.csv for this run
    if [ -f "$PPROF_DIR/timing.csv" ]; then
        cp "$PPROF_DIR/timing.csv" "$OUTPUT_DIR/${branch}_run${iteration}_timing.csv"
    fi

    echo "$analyzer_time"
}

# Run benchmarks for a branch
run_branch_benchmarks() {
    local branch="$1"
    local results_file="$2"

    log_info "Checking out $branch..."
    git checkout "$branch" 2>/dev/null || \
    git checkout "origin/$branch" 2>/dev/null || \
    git checkout "fork/$branch" 2>/dev/null

    echo "# Results for $branch" > "$results_file"
    echo "# Timestamp: $(date)" >> "$results_file"
    echo "# Targets: $BUILD_TARGETS" >> "$results_file"
    echo "# Metric: Total nogo analyzer time (ms)" >> "$results_file"
    echo "iteration,analyzer_time_ms" >> "$results_file"

    local total=0
    for i in $(seq 1 $ITERATIONS); do
        log_info "  Run $i/$ITERATIONS..."
        local elapsed=$(run_build "$branch" "$i")
        echo "$i,$elapsed" >> "$results_file"
        total=$((total + elapsed))
        log_info "  Analyzer time: ${elapsed}ms"
    done

    local avg=$((total / ITERATIONS))
    echo "# Average: ${avg}ms" >> "$results_file"
    echo "$avg"
}

# Main execution
main() {
    echo "=============================================="
    echo "nogo Benchmark: Baseline vs Patched"
    echo "=============================================="
    echo ""
    echo "Configuration:"
    echo "  Iterations:     $ITERATIONS"
    echo "  Build targets:  $BUILD_TARGETS"
    echo "  Output dir:     $OUTPUT_DIR"
    echo "  Metric:         Total nogo analyzer time (pprof)"
    echo ""

    cd "$REPO_ROOT"

    # Check branches exist
    if ! branch_exists "$BASELINE_BRANCH"; then
        log_error "Branch '$BASELINE_BRANCH' not found"
        log_info "Fetch with: git fetch fork $BASELINE_BRANCH:$BASELINE_BRANCH"
        exit 1
    fi

    if ! branch_exists "$PATCHED_BRANCH"; then
        log_error "Branch '$PATCHED_BRANCH' not found"
        log_info "Fetch with: git fetch fork $PATCHED_BRANCH:$PATCHED_BRANCH"
        exit 1
    fi

    # Save current state
    save_git_state
    log_info "Saved git state (branch: $ORIGINAL_BRANCH)"
    echo ""

    # Run baseline benchmarks
    echo "=============================================="
    echo "Running BASELINE benchmarks ($BASELINE_BRANCH)"
    echo "=============================================="
    baseline_avg=$(run_branch_benchmarks "$BASELINE_BRANCH" "$OUTPUT_DIR/baseline.csv")
    log_success "Baseline average: ${baseline_avg}ms"
    echo ""

    # Run patched benchmarks
    echo "=============================================="
    echo "Running PATCHED benchmarks ($PATCHED_BRANCH)"
    echo "=============================================="
    patched_avg=$(run_branch_benchmarks "$PATCHED_BRANCH" "$OUTPUT_DIR/patched.csv")
    log_success "Patched average: ${patched_avg}ms"
    echo ""

    # Calculate and display results
    if [ "$baseline_avg" -gt 0 ] && [ "$patched_avg" -gt 0 ]; then
        diff_ms=$((baseline_avg - patched_avg))
        # Calculate percentage with awk to avoid bc issues
        improvement=$(awk "BEGIN {printf \"%.1f\", ($diff_ms * 100) / $baseline_avg}")

        echo "=============================================="
        echo "RESULTS"
        echo "=============================================="
        echo ""
        echo "  Baseline (no patch):  ${baseline_avg}ms"
        echo "  Patched:              ${patched_avg}ms"
        echo "  ----------------------------------------"
        echo "  Difference:           ${diff_ms}ms"
        echo "  Improvement:          ${improvement}%"
        echo ""

        # Save summary
        cat > "$OUTPUT_DIR/summary.txt" << EOF
nogo Benchmark Results
======================
Date: $(date)
Iterations: $ITERATIONS
Build targets: $BUILD_TARGETS
Metric: Total nogo analyzer time (pprof timing.csv)

Results:
  Baseline average: ${baseline_avg}ms
  Patched average:  ${patched_avg}ms
  Difference:       ${diff_ms}ms
  Improvement:      ${improvement}%

Files:
  baseline.csv - Individual baseline run times
  patched.csv  - Individual patched run times
  *_timing.csv - Raw timing data per run
EOF
    else
        log_error "Could not calculate results (baseline=$baseline_avg, patched=$patched_avg)"
        log_info "Check that pprof profiling is enabled in the benchmark branches"
    fi

    log_success "Results saved to: $OUTPUT_DIR"
    echo ""
    echo "To view detailed timing data:"
    echo "  cat $OUTPUT_DIR/baseline.csv"
    echo "  cat $OUTPUT_DIR/patched.csv"
}

main "$@"
