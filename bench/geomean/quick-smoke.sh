#!/usr/bin/env bash
# quick-smoke.sh [label] — the ~5-minute QUICK SMOKE: the iteration scoreboard for a performance lane on ONE box.
#
# A subset of the 30-minute J smoke (j-smoke.sh), priced from this box's measured walls (2026-11-22, a 4-core cloud
# session box, CP14 pair 9d4bc660): the six counted kostya (~12 s), plb2/matmul and plb2/nqueen (~19 s, compile+run
# wall), and three jolt benches across the runtime range — tak (~80 s wall, 0.1 s self-timed mean), fib (~80 s, 0.3 s)
# and nth-access (~95 s, 3.6 s): ~4.8 min. Same harness as every sitting (sitting.mjs, its answers checked against the
# references, its 0-ms rule), so a quick number and a full number differ only in composition.
#
# What it is for: run it before and after a change, on the same box, and read quick-compare.py's per-bench deltas. The
# quick geomean is a subset number — never compare it to the J smoke's or the full sitting's headline.
#
#   bench/geomean/quick-smoke.sh cp14            # writes bench/quick/runs-quick-<label>-<date>.json and prints the table
#   python3 bench/geomean/quick-compare.py bench/quick/<before>.json bench/quick/<after>.json
set -uo pipefail
cd "$(dirname "$0")/../.."
LABEL="${1:-$(git rev-parse --short HEAD)}"
OUT="bench/quick/runs-quick-${LABEL}-$(date -u +%Y-%m-%d).json"
mkdir -p bench/quick
ONLY="kostya/primes,kostya/json-heap,kostya/json-typed,kostya/base64,kostya/matmul,kostya/brainfuck,plb2/matmul,plb2/nqueen,jolt/tak,jolt/fib,jolt/nth-access"
echo "quick smoke: label $LABEL · tip $(git rev-parse --short HEAD) · builder $(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · load $(cut -d' ' -f1-3 /proc/loadavg)"
s=$(date +%s)
node bench/geomean/sitting.mjs --box "quick-$(hostname | cut -c1-12)" --timeout-ms 300000 --only "$ONLY" --out "$OUT" > "bench/quick/sitting-${LABEL}.log" 2>&1
echo "sitting rc=$? wall=$(( $(date +%s) - s ))s -> $OUT"
python3 bench/geomean/quick-compare.py "$OUT"
