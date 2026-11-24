#!/usr/bin/env bash
# quick-smoke.sh [label] — the ~5-minute QUICK SMOKE: the iteration scoreboard for a performance lane on ONE box.
#
# A subset of the 30-minute J smoke (j-smoke.sh) holding ONLY benches that run VS, priced from measured walls:
# plb2 nqueen, matmul, sudoku, bedcov (compile+run wall; J-smoke walls 12 + 6 + 19 + 54 s) and jolt fib and transients
# (self-timed means; ~90 s wall each, most of it the Java prelude's compile): ~4.6 min. Same harness as every sitting
# (sitting.mjs, its answers checked against the references, its 0-ms rule).
#
# NOT IN IT, ON PURPOSE (2026-11-22): the kostya entries. Every one is `node bench/kostya/<x>.js` — plain Node.js, no
# VS anywhere on its path (their imports are node:* only) — so a kostya number measures Node, and its swing between
# sittings is Node's (brainfuck 3.14 s -> 4.27 s across two sittings of one VS pair). The first version of this smoke
# carried six of them and its geomean was half Node. jolt tak was dropped too: a 0.1-s mean, the noisiest row.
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
ONLY="plb2/nqueen,plb2/matmul,plb2/sudoku,plb2/bedcov,jolt/fib,jolt/transients"
echo "quick smoke: label $LABEL · tip $(git rev-parse --short HEAD) · builder $(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · load $(cut -d' ' -f1-3 /proc/loadavg)"
s=$(date +%s)
node bench/geomean/sitting.mjs --box "quick-$(hostname | cut -c1-12)" --timeout-ms 300000 --only "$ONLY" --out "$OUT" > "bench/quick/sitting-${LABEL}.log" 2>&1
echo "sitting rc=$? wall=$(( $(date +%s) - s ))s -> $OUT"
python3 bench/geomean/quick-compare.py "$OUT"
