#!/bin/bash
# F3e baseline: VS_RUNG=why compiles of the two demote test files on installed pair 61a516ab.
cd ~/workspace/wt/vs-1brc-lemit/vs || exit 1
export PATH=/home/hatch/.local/bin:$PATH
O=bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs
echo "start $(date -u +%H:%M:%S) UTC load $(cut -d' ' -f1-3 /proc/loadavg)" > $O/baseline.log
for prog in rung_demote_split_test rung_undemote_test; do
  t0=$EPOCHREALTIME
  VS_RUNG=why timeout 1200 bash scripts/vs-wasm-leg --cli compile test/vs/$prog.vs -o $O/$prog.why.wasm > $O/why-$prog.out 2> $O/why-$prog.err
  rc=$?
  t1=$EPOCHREALTIME
  echo "$prog rc=$rc wall=$(echo "$t1 $t0" | awk '{printf "%.1f", $1-$2}')s load $(cut -d' ' -f1-3 /proc/loadavg)" >> $O/baseline.log
done
echo "done $(date -u +%H:%M:%S) UTC" >> $O/baseline.log
