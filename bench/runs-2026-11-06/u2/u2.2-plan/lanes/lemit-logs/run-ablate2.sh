#!/bin/bash
cd ~/workspace/wt/vs-1brc-lemit/vs || exit 1
export PATH=/home/hatch/.local/bin:$PATH
O=bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs
t0=$EPOCHREALTIME
VS_RUNG=why VS_F3e=0 timeout 1200 bash scripts/vs-wasm-leg --cli compile bench/1brc/bench_mmap.vs -o $O/bench_mmap.f3e0.wasm > $O/why-bench_mmap-f3e0.out 2> $O/why-bench_mmap-f3e0.err
echo "bench_mmap f3e0 rc=$? wall=$(echo "$EPOCHREALTIME $t0" | awk '{printf "%.1f", $1-$2}')s load $(cut -d' ' -f1-3 /proc/loadavg)" > $O/ablate2.log
