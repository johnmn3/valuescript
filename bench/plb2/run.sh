#!/usr/bin/env bash
#
# plb2 benchmark suite — ValueScript vs Node.js (vanilla JavaScript)
#
# Runs all 4 plb2 benchmarks (nqueen, matmul, sudoku, bedcov) in both
# vanilla Node.js and ValueScript, reporting wall-clock times for comparison.
#
# Usage:
#   cd valuescript && bash bench/plb2/run.sh          # full benchmarks
#   cd valuescript && bash bench/plb2/run.sh --quick   # reduced sizes for testing
#
# Requires: node (v20+)
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$PROJ_DIR"

# PORT (bench/language-suites-port, 2026-11-20): spring invoked the retired
# JS-host launcher `node bin/valuescript.js`; present-day VS runs through
# bin/vs (wasm leg) with the explicit `run` verb.
VALUESCRIPT="bin/vs run"
QUICK=false

if [[ "${1:-}" == "--quick" ]]; then
  QUICK=true
fi

echo "═══════════════════════════════════════════════════════════"
echo "  plb2 Benchmarks — ValueScript vs Node.js"
echo "═══════════════════════════════════════════════════════════"
echo ""
echo "System: $(uname -ms)"
echo "Node:   $(node --version)"
echo ""

# Benchmark parameters
if $QUICK; then
  NQUEEN_N=12
  MATMUL_N=500
  SUDOKU_N=10
  BEDCOV_N=100000
  echo "Mode:   QUICK (reduced sizes for testing)"
else
  NQUEEN_N=15
  MATMUL_N=1500
  SUDOKU_N=200
  BEDCOV_N=1000000
  echo "Mode:   FULL (plb2 standard sizes)"
fi
echo ""

# Time a command, report wall-clock seconds
bench() {
  local label="$1"
  shift
  local start end elapsed
  start=$(date +%s%N)
  "$@" > /dev/null 2>&1
  end=$(date +%s%N)
  elapsed=$(awk "BEGIN{printf \"%.3f\", ($end - $start) / 1000000000}")
  printf "  %-12s %8ss\n" "$label" "$elapsed"
}

# Verify correctness by comparing outputs
verify() {
  local name="$1" js_cmd="$2" vs_cmd="$3"
  local js_out vs_out
  js_out=$(eval "$js_cmd" 2>/dev/null | head -1)
  vs_out=$(eval "$vs_cmd" 2>/dev/null | head -1)
  if [[ "$js_out" == "$vs_out" ]]; then
    printf "  %-12s ✓ (both: %s)\n" "$name" "$js_out"
  else
    printf "  %-12s ✗ JS=%s VS=%s\n" "$name" "$js_out" "$vs_out"
  fi
}

echo "───────────────────────────────────────────────────────────"
echo "  Correctness Check"
echo "───────────────────────────────────────────────────────────"
verify "nqueen" \
  "node bench/plb2/nqueen.js 8" \
  "$VALUESCRIPT bench/plb2/nqueen.vs 8"
verify "matmul" \
  "node bench/plb2/matmul.js 100" \
  "$VALUESCRIPT bench/plb2/matmul.vs 100"
verify "sudoku" \
  "node bench/plb2/sudoku.js 1" \
  "$VALUESCRIPT bench/plb2/sudoku.vs 1"
verify "bedcov" \
  "node bench/plb2/bedcov.js 1000" \
  "$VALUESCRIPT bench/plb2/bedcov.vs 1000"
echo ""

echo "───────────────────────────────────────────────────────────"
echo "  1. nqueen (n=$NQUEEN_N)"
echo "───────────────────────────────────────────────────────────"
bench "Node.js" node bench/plb2/nqueen.js "$NQUEEN_N"
bench "ValueScript" $VALUESCRIPT bench/plb2/nqueen.vs "$NQUEEN_N"
echo ""

echo "───────────────────────────────────────────────────────────"
echo "  2. matmul (n=$MATMUL_N)"
echo "───────────────────────────────────────────────────────────"
bench "Node.js" node bench/plb2/matmul.js "$MATMUL_N"
bench "ValueScript" $VALUESCRIPT bench/plb2/matmul.vs "$MATMUL_N"
echo ""

echo "───────────────────────────────────────────────────────────"
echo "  3. sudoku (n=$SUDOKU_N × 20 puzzles)"
echo "───────────────────────────────────────────────────────────"
bench "Node.js" node bench/plb2/sudoku.js "$SUDOKU_N"
bench "ValueScript" $VALUESCRIPT bench/plb2/sudoku.vs "$SUDOKU_N"
echo ""

echo "───────────────────────────────────────────────────────────"
echo "  4. bedcov (n=$BEDCOV_N)"
echo "───────────────────────────────────────────────────────────"
bench "Node.js" node bench/plb2/bedcov.js "$BEDCOV_N"
bench "ValueScript" $VALUESCRIPT bench/plb2/bedcov.vs "$BEDCOV_N"
echo ""

echo "═══════════════════════════════════════════════════════════"
echo "  Done."
echo "═══════════════════════════════════════════════════════════"
