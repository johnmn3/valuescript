#!/bin/bash
cd ~/workspace/wt/vs-1brc-lemit/vs || exit 1
export PATH=/home/hatch/.local/bin:$PATH
O=bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs
t0=$EPOCHREALTIME
VS_RUNG=why timeout 1200 bash scripts/vs-wasm-leg --cli compile bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs/probe-split.vs -o $O/probe-split.wasm > $O/why-probe-split.out 2> $O/why-probe-split.err
echo "probe-split rc=$? wall=$(echo "$EPOCHREALTIME $t0" | awk '{printf "%.1f", $1-$2}')s load $(cut -d' ' -f1-3 /proc/loadavg)" > $O/probe.log
