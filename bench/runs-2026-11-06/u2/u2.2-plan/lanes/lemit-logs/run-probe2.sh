#!/bin/bash
cd ~/workspace/wt/vs-1brc-lemit/vs || exit 1
export PATH=/home/hatch/.local/bin:$PATH
O=bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs
t0=$EPOCHREALTIME
VS_RUNG=why timeout 1200 bash scripts/vs-wasm-leg --cli compile bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs/probe-split2.vs -o $O/probe-split2.wasm > $O/why-probe-split2.out 2> $O/why-probe-split2.err
echo "probe-split2 rc=$? wall=$(echo "$EPOCHREALTIME $t0" | awk '{printf "%.1f", $1-$2}')s load $(cut -d' ' -f1-3 /proc/loadavg)" > $O/probe.log
