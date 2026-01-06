#!/bin/bash
# Aggregate pprof profiles from nogo runs.
#
# Usage:
#   ./aggregate_profiles.sh [profile_dir] [output_dir]
#
# This script merges multiple pprof profiles from nogo analyzer runs
# into aggregate profiles that can be compared.
#
# Prerequisites:
#   1. Enable profiling:  mkdir -p /tmp/nogo_pprof && touch /tmp/nogo_pprof/.enabled
#   2. Run bazel build:   bazel clean --expunge && bazel build //...
#   3. Run this script:   ./aggregate_profiles.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

PROFILE_DIR="${1:-/tmp/nogo_pprof}"
OUTPUT_DIR="${2:-$SCRIPT_DIR/results/nogo_profiles_$(date +%Y%m%d_%H%M%S)}"

mkdir -p "$OUTPUT_DIR"

echo "=============================================="
echo "nogo Profile Aggregation"
echo "=============================================="
echo "Input directory:  $PROFILE_DIR"
echo "Output directory: $OUTPUT_DIR"
echo ""

if [ ! -d "$PROFILE_DIR" ]; then
    echo "ERROR: Profile directory does not exist: $PROFILE_DIR"
    echo ""
    echo "To generate profiles:"
    echo "  1. mkdir -p $PROFILE_DIR && touch $PROFILE_DIR/.enabled"
    echo "  2. bazel clean --expunge && bazel build //..."
    exit 1
fi

# Count profiles
HEAP_COUNT=$(find "$PROFILE_DIR" -name "*_heap.prof" 2>/dev/null | wc -l | tr -d ' ')

echo "Found profiles:"
echo "  Heap profiles: $HEAP_COUNT"
echo ""

if [ "$HEAP_COUNT" -eq 0 ]; then
    echo "ERROR: No profiles found in $PROFILE_DIR"
    exit 1
fi

# Copy timing data if it exists
if [ -f "$PROFILE_DIR/timing.csv" ]; then
    cp "$PROFILE_DIR/timing.csv" "$OUTPUT_DIR/"
    echo "Copied timing.csv"
fi

# Get unique analyzer names from heap profiles
echo "Aggregating heap profiles by analyzer..."
ANALYZERS=$(find "$PROFILE_DIR" -name "*_heap.prof" -exec basename {} \; | \
    sed 's/.*_\([^_]*\)_heap\.prof/\1/' | sort -u)

for analyzer in $ANALYZERS; do
    files=$(find "$PROFILE_DIR" -name "*_${analyzer}_heap.prof" 2>/dev/null | tr '\n' ' ')
    file_count=$(echo "$files" | wc -w | tr -d ' ')
    output="$OUTPUT_DIR/${analyzer}_heap_merged.prof"

    if [ "$file_count" -eq 1 ]; then
        cp $files "$output"
        echo "  $analyzer: copied 1 profile"
    elif [ "$file_count" -gt 1 ]; then
        echo "  $analyzer: merging $file_count profiles..."
        # Use go tool pprof to merge profiles
        go tool pprof -proto $files > "$output" 2>/dev/null || cp $(echo $files | awk '{print $1}') "$output"
    fi
done

# Create all-analyzers aggregate
echo ""
echo "Creating aggregate profile across all analyzers..."

ALL_HEAP=$(find "$PROFILE_DIR" -name "*_heap.prof" 2>/dev/null | head -100 | tr '\n' ' ')
if [ -n "$ALL_HEAP" ]; then
    echo "  Merging all heap profiles..."
    go tool pprof -proto $ALL_HEAP > "$OUTPUT_DIR/all_heap_merged.prof" 2>/dev/null || true
fi

# Generate text reports
echo ""
echo "Generating text reports..."
for f in "$OUTPUT_DIR"/*_merged.prof; do
    [ -f "$f" ] || continue
    report="${f%.prof}.txt"
    echo "  $(basename "$f") -> $(basename "$report")"
    go tool pprof -text -nodecount=50 "$f" > "$report" 2>/dev/null || true
done

echo ""
echo "=============================================="
echo "Aggregation Complete"
echo "=============================================="
echo ""
echo "Output files:"
ls -la "$OUTPUT_DIR"/*.prof 2>/dev/null | awk '{print "  " $NF}'
echo ""
echo "Text reports:"
ls -la "$OUTPUT_DIR"/*.txt 2>/dev/null | awk '{print "  " $NF}'
echo ""
echo "To view profiles interactively:"
echo "  go tool pprof -http=:8080 $OUTPUT_DIR/all_heap_merged.prof"
echo ""
echo "To compare with baseline profiles:"
echo "  go tool pprof -base baseline/all_heap_merged.prof $OUTPUT_DIR/all_heap_merged.prof"
