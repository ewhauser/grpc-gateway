#!/bin/bash
# Fully reproducible nogo benchmark comparison using git branches.
#
# This script compares nogo build performance between:
# - nogo-benchmark-baseline: Without objectpath allocations patch
# - nogo-benchmark-patched: With objectpath allocations patch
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
#
# The script will:
#   1. Save your current git state
#   2. Run builds on each branch and collect timing data
#   3. Restore your original git state
#   4. Display comparison results

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Configuration
ITERATIONS="${1:-3}"
BASELINE_BRANCH="nogo-benchmark-baseline"
PATCHED_BRANCH="nogo-benchmark-patched"
BUILD_TARGETS="//utilities/... //internal/..."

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
        git checkout "$ORIGINAL_COMMIT" 2>/dev/null
    else
        git checkout "$ORIGINAL_BRANCH" 2>/dev/null
    fi

    if [ "$STASHED" = true ]; then
        log_info "Restoring stashed changes..."
        git stash pop 2>/dev/null || log_warning "Could not restore stash automatically"
    fi
}

# Trap to ensure we restore git state on exit
cleanup() {
    local exit_code=$?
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
    git rev-parse --verify "origin/$branch" &>/dev/null
}

# Run a single build and return elapsed time in milliseconds
run_build() {
    local branch="$1"
    local iteration="$2"

    # Clean build
    bazel clean --expunge &>/dev/null

    # Time the build
    local start=$(date +%s%N)
    # Allow build to fail (nogo errors are expected)
    bazel build $BUILD_TARGETS 2>&1 | grep -E "(Elapsed time|ERROR:.*nogo)" > "$OUTPUT_DIR/${branch}_run${iteration}.log" || true
    local end=$(date +%s%N)

    local elapsed_ms=$(( (end - start) / 1000000 ))
    echo "$elapsed_ms"
}

# Run benchmarks for a branch
run_branch_benchmarks() {
    local branch="$1"
    local results_file="$2"

    log_info "Checking out $branch..."
    git checkout "$branch" 2>/dev/null || git checkout "origin/$branch" 2>/dev/null

    echo "# Results for $branch" > "$results_file"
    echo "# Timestamp: $(date)" >> "$results_file"
    echo "# Targets: $BUILD_TARGETS" >> "$results_file"
    echo "iteration,elapsed_ms" >> "$results_file"

    local total=0
    for i in $(seq 1 $ITERATIONS); do
        log_info "  Run $i/$ITERATIONS..."
        local elapsed=$(run_build "$branch" "$i")
        echo "$i,$elapsed" >> "$results_file"
        total=$((total + elapsed))
        log_info "  Completed in ${elapsed}ms"
    done

    local avg=$((total / ITERATIONS))
    echo "# Average: ${avg}ms" >> "$results_file"
    echo "$avg"
}

# Calculate percentage difference
calc_improvement() {
    local baseline="$1"
    local patched="$2"
    echo "scale=1; (($baseline - $patched) * 100) / $baseline" | bc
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
    echo ""

    cd "$REPO_ROOT"

    # Check branches exist
    if ! branch_exists "$BASELINE_BRANCH"; then
        log_error "Branch '$BASELINE_BRANCH' not found"
        log_info "Please ensure the benchmark branches exist. See NOGO_BENCHMARKING.md"
        exit 1
    fi

    if ! branch_exists "$PATCHED_BRANCH"; then
        log_error "Branch '$PATCHED_BRANCH' not found"
        log_info "Please ensure the benchmark branches exist. See NOGO_BENCHMARKING.md"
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
    improvement=$(calc_improvement "$baseline_avg" "$patched_avg")
    diff_ms=$((baseline_avg - patched_avg))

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

Results:
  Baseline average: ${baseline_avg}ms
  Patched average:  ${patched_avg}ms
  Difference:       ${diff_ms}ms
  Improvement:      ${improvement}%

Files:
  baseline.csv - Individual baseline run times
  patched.csv  - Individual patched run times
EOF

    log_success "Results saved to: $OUTPUT_DIR"
    echo ""
    echo "To view detailed logs:"
    echo "  cat $OUTPUT_DIR/baseline.csv"
    echo "  cat $OUTPUT_DIR/patched.csv"
}

main "$@"
