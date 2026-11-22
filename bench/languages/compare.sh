#!/usr/bin/env bash
#
# Run ValueScript head-to-head against other interpreted languages.
#
# Usage:
#   bash bench/languages/compare.sh [/path/to/languages]
#
# Compares against: Babashka, Python, Ruby (if available).
# Uses the bddicken/languages framework for fair in-process timing.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
LANGUAGES_DIR="${1:-$(cd "$PROJ_DIR/.." && pwd)/languages}"

if [ ! -f "$LANGUAGES_DIR/languages.sh" ]; then
  echo "Error: languages repo not found at $LANGUAGES_DIR"
  exit 1
fi

RUN_MS="${RUN_MS:-10000}"
WARMUP_MS="${WARMUP_MS:-2000}"

echo "=== Language Comparison ==="
echo ""
echo "System: $(uname -ms)"
echo "Node:   $(node --version)"
echo "Run:    ${RUN_MS}ms  Warmup: ${WARMUP_MS}ms"
echo ""

run_bench() {
  local name="$1"
  local cmd="$2"
  local result
  result=$(eval "$cmd" 2>/dev/null) || true
  if [ -n "$result" ]; then
    local mean
    mean=$(echo "$result" | awk -F',' '{printf "%.0f", $1}')
    printf "  %-12s %6sms\n" "$name" "$mean"
  else
    printf "  %-12s %s\n" "$name" "(not available)"
  fi
}

# --- Fibonacci ---
echo "## Fibonacci(37)"
cd "$LANGUAGES_DIR/fibonacci"
run_bench "ValueScript" "valuescript run valuescript/run.clj $RUN_MS $WARMUP_MS 37"
[ -f bb/run.clj ] && command -v bb &>/dev/null && \
  run_bench "Babashka" "bb bb/run.clj $RUN_MS 0 37"
[ -f py/run.py ] && command -v python3.12 &>/dev/null && \
  run_bench "Python" "python3.12 py/run.py $RUN_MS $WARMUP_MS 37"
[ -f ruby/run.rb ] && command -v ruby &>/dev/null && \
  run_bench "Ruby" "ruby ruby/run.rb $RUN_MS $WARMUP_MS 37"
echo ""

# --- Levenshtein ---
echo "## Levenshtein (71 words)"
cd "$LANGUAGES_DIR/levenshtein"
run_bench "ValueScript" "valuescript run valuescript/run.clj $RUN_MS $WARMUP_MS levenshtein-words.txt"
[ -f bb/run.clj ] && command -v bb &>/dev/null && \
  run_bench "Babashka" "bb bb/run.clj $RUN_MS 0 levenshtein-words.txt"
[ -f py/run.py ] && command -v python3.12 &>/dev/null && \
  run_bench "Python" "python3.12 py/run.py $RUN_MS $WARMUP_MS levenshtein-words.txt"
[ -f ruby/run.rb ] && command -v ruby &>/dev/null && \
  run_bench "Ruby" "ruby ruby/run.rb $RUN_MS $WARMUP_MS levenshtein-words.txt"
echo ""

# --- Hello World (startup) ---
echo "## Hello World (startup time, 10 runs)"
measure_startup() {
  local name="$1"
  local cmd="$2"
  local total=0
  local runs=10
  for i in $(seq 1 $runs); do
    local start end ms
    start=$(date +%s%N)
    eval "$cmd" >/dev/null 2>&1
    end=$(date +%s%N)
    ms=$(( (end - start) / 1000000 ))
    total=$((total + ms))
  done
  local mean=$((total / runs))
  printf "  %-12s %6sms\n" "$name" "$mean"
}
cd "$LANGUAGES_DIR/hello-world"
measure_startup "ValueScript" "valuescript run valuescript/run.clj 1 0"
[ -f bb/run.clj ] && command -v bb &>/dev/null && \
  measure_startup "Babashka" "bb bb/run.clj 1 0"
[ -f py/run.py ] && command -v python3.12 &>/dev/null && \
  measure_startup "Python" "python3.12 py/run.py 1 0"
[ -f ruby/run.rb ] && command -v ruby &>/dev/null && \
  measure_startup "Ruby" "ruby ruby/run.rb 1 0"
echo ""

echo "=== Done ==="
