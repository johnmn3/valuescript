#!/bin/bash
# bench/run_all.sh — Run all ValueScript benchmarks and print a summary.
#
# Usage:
#   ./bench/run_all.sh           # full suite
#   ./bench/run_all.sh --quick   # reduced iterations for CI
set -euo pipefail

cd "$(dirname "$0")/.."

QUICK=0
for arg in "$@"; do
  case "$arg" in
    --quick) QUICK=1 ;;
  esac
done

echo "════════════════════════════════════════════════════════════════"
echo "  ValueScript Performance Suite"
echo "  $(date -Iseconds)"
echo "  Node.js $(node --version)"
bb_ver=$(bb --version 2>/dev/null || echo "not installed")
echo "  Babashka: $bb_ver"
echo "════════════════════════════════════════════════════════════════"

# ── Cross-runtime comparison ──
echo ""
echo "▶ Cross-runtime comparison (full process time)"
echo ""
if [ "$QUICK" -eq 1 ]; then
  node bench/cross_runtime.js --runs 3
else
  node bench/cross_runtime.js --runs 5
fi

echo ""
echo "════════════════════════════════════════════════════════════════"
echo "  Done."
echo "════════════════════════════════════════════════════════════════"
