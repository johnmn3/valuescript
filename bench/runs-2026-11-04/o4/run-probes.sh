#!/usr/bin/env bash
# run-probes.sh — O4: October's boxing probes (perf-history 2026-10, js/parseInt -> parse-long) on the tree's pair:
# compiled by the worktree's launcher, run at 1M / 2M / 4M under run-perf's wasmtime invocation, measured by measure1.py.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../../.." && pwd)"; LEG="$ROOT/vs/scripts/vs-wasm-leg"
M="$ROOT/test/up1-conformance/perf/measure1.py"
W=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 -C inlining=y)
for p in ${PROBES:-box_big box_small arr_small}; do
  ( cd "$HERE" && timeout 120 bash "$LEG" --cli compile "$p.vs" ) > "$HERE/$p.compile.txt" 2>&1 || { echo "$p: compile rc $?"; continue; }
  python3 "$M" /dev/null /dev/null 60 "$HERE" -- "${W[@]}" "$p.wasm" 1000 > /dev/null
  for n in 1000000 2000000 4000000; do
    echo "PROBE $p n=$n $(python3 "$M" "$HERE/$p.$n.out" "$HERE/$p.$n.err" 120 "$HERE" -- "${W[@]}" "$p.wasm" $n) out=$(head -c 40 "$HERE/$p.$n.out" | tr '\n' ' ')"
  done
done
