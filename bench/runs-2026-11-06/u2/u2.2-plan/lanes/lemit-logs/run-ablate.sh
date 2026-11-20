#!/bin/bash
# EMIT-2 ablation baseline: VS_F3e=0 (emitter undemote attempt OFF) + VS_RUNG=why, installed pair.
cd ~/workspace/wt/vs-1brc-lemit/vs || exit 1
export PATH=/home/hatch/.local/bin:$PATH
O=bench/runs-2026-11-06/u2/u2.2-plan/lanes/lemit-logs
echo "start $(date -u +%H:%M:%S) UTC load $(cut -d' ' -f1-3 /proc/loadavg)" > $O/ablate.log
for prog in rung_demote_split_test rung_undemote_test; do
  t0=$EPOCHREALTIME
  VS_RUNG=why VS_F3e=0 timeout 1200 bash scripts/vs-wasm-leg --cli compile test/vs/$prog.vs -o $O/$prog.f3e0.wasm > $O/why-$prog-f3e0.out 2> $O/why-$prog-f3e0.err
  rc=$?
  t1=$EPOCHREALTIME
  echo "$prog rc=$rc wall=$(echo "$t1 $t0" | awk '{printf "%.1f", $1-$2}')s load $(cut -d' ' -f1-3 /proc/loadavg)" >> $O/ablate.log
done
echo "done $(date -u +%H:%M:%S) UTC" >> $O/ablate.log
