#!/usr/bin/env bash
#
# Run ValueScript against the bddicken/languages benchmark suite.
#
# Usage:
#   bash bench/languages/run.sh [/path/to/languages]
#
# If no path is given, looks for ../languages relative to the valuescript dir.
# Runs all 4 benchmarks: fibonacci, loops, levenshtein, hello-world.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
LANGUAGES_DIR="${1:-$(cd "$PROJ_DIR/.." && pwd)/languages}"

if [ ! -f "$LANGUAGES_DIR/languages.sh" ]; then
  echo "Error: languages repo not found at $LANGUAGES_DIR"
  echo "Clone it:  git clone https://github.com/bddicken/languages.git $LANGUAGES_DIR"
  echo "Then run:  bash $SCRIPT_DIR/setup.sh $LANGUAGES_DIR"
  exit 1
fi

# Ensure benchmarks are installed
if [ ! -f "$LANGUAGES_DIR/fibonacci/valuescript/run.clj" ]; then
  echo "Installing ValueScript benchmarks..."
  bash "$SCRIPT_DIR/setup.sh" "$LANGUAGES_DIR"
fi

# PORT (bench/language-suites-port, 2026-11-20): present-day bin/vs needs
# the explicit `run` verb for .clj files — the bare-file form is .vs-only
# (measured: `vs bench/languages/hello_world.clj` -> "unknown verb", while
# `vs file.vs` runs). All invocations below are `valuescript run ...`;
# `valuescript` itself still comes from `npm link` (package.json bin).
# Check valuescript is on PATH
if ! command -v valuescript &>/dev/null; then
  echo "Error: 'valuescript' not on PATH. Run: cd $PROJ_DIR && npm link"
  exit 1
fi

RUN_MS="${RUN_MS:-10000}"
WARMUP_MS="${WARMUP_MS:-2000}"

echo "=== ValueScript Language Benchmarks ==="
echo ""
echo "System: $(uname -ms)"
echo "Node:   $(node --version)"
echo "Run:    ${RUN_MS}ms  Warmup: ${WARMUP_MS}ms"
echo ""

# --- Fibonacci ---
echo "## Fibonacci(37)"
cd "$LANGUAGES_DIR/fibonacci"
result=$(valuescript run valuescript/run.clj "$RUN_MS" "$WARMUP_MS" 37 2>&1)
mean=$(echo "$result" | awk -F',' '{printf "%.0f", $1}')
runs=$(echo "$result" | awk -F',' '{print $5}')
echo "  ${mean}ms mean (${runs} runs)"
echo "  check: $(./check-output.sh "$result" 2>&1)"
echo ""

# --- Loops ---
echo "## Loops(40)"
cd "$LANGUAGES_DIR/loops"
result=$(valuescript run valuescript/run.clj "$RUN_MS" "$WARMUP_MS" 40 2>&1)
mean=$(echo "$result" | awk -F',' '{printf "%.0f", $1}')
runs=$(echo "$result" | awk -F',' '{print $5}')
echo "  ${mean}ms mean (${runs} runs)"
echo "  check: $(./check-output.sh "$result" 2>&1)"
echo ""

# --- Levenshtein ---
echo "## Levenshtein (71 words)"
cd "$LANGUAGES_DIR/levenshtein"
result=$(valuescript run valuescript/run.clj "$RUN_MS" "$WARMUP_MS" levenshtein-words.txt 2>&1)
mean=$(echo "$result" | awk -F',' '{printf "%.0f", $1}')
runs=$(echo "$result" | awk -F',' '{print $5}')
echo "  ${mean}ms mean (${runs} runs)"
echo "  check: $(./check-output.sh "$result" 2>&1)"
echo ""

# --- Hello World ---
echo "## Hello World (startup time)"
cd "$LANGUAGES_DIR/hello-world"
total=0
runs=10
for i in $(seq 1 $runs); do
  start=$(date +%s%N)
  valuescript run valuescript/run.clj 1 0 >/dev/null 2>&1
  end=$(date +%s%N)
  ms=$(( (end - start) / 1000000 ))
  total=$((total + ms))
done
mean=$((total / runs))
echo "  ${mean}ms mean startup (${runs} runs)"
result=$(valuescript run valuescript/run.clj 1 0 2>&1)
echo "  check: $(./check-output.sh "$result" 2>&1)"
echo ""

echo "=== Done ==="
