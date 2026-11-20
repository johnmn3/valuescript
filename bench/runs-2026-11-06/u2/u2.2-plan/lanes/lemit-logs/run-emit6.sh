#!/bin/bash
# EMIT-6 experiment (DEC EMIT-6): VS_RUNG=why compiles on installed pair 61a516ab, no edits.
cd ~/workspace/wt/vs-1brc-lemit/vs || exit 1
export PATH=/home/hatch/.local/bin:$PATH
O=bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs
echo "start $(date -u +%H:%M:%S) UTC load $(cut -d' ' -f1-3 /proc/loadavg)" > $O/emit6.log
for prog in bench_mmap vanilla_1brc; do
  src=bench/1brc/$prog.vs
  t0=$EPOCHREALTIME
  VS_RUNG=why timeout 1200 bash scripts/vs-wasm-leg --cli compile $src -o $O/$prog.why.wasm > $O/why-$prog.out 2> $O/why-$prog.err
  rc=$?
  t1=$EPOCHREALTIME
  echo "$prog rc=$rc wall=$(echo "$t1 $t0" | awk '{printf "%.1f", $1-$2}')s out_bytes=$(wc -c < $O/$prog.why.wasm 2>/dev/null || echo NA) load $(cut -d' ' -f1-3 /proc/loadavg)" >> $O/emit6.log
done
echo "done $(date -u +%H:%M:%S) UTC" >> $O/emit6.log
