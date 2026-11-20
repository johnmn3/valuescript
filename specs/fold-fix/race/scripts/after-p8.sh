#!/usr/bin/env bash
# after-p8.sh <stage>...   pair 8 on this box (wt-collate): vanilla AS WRITTEN through the landed compiler
#   trace   compile vanilla with VS_ROW_TRACE=1 (the hook's decisions), and with VS_F6=0
#   rows    REPS rounds: vanilla as written · bench_stream · cfast × v500k, m5 × 1w, 4w (hash vs cfast)
#   edge    the edge probe (64 rows) at 1w and 4w; the edge inputs through vanilla as written against stock vanilla
#   tests   fold_site · fold_par · file_range · bytewin_d
# One line a row in /home/user/build/bench/runs/after-p8-<stage>.log.
set -u -o pipefail
S=/home/user/build/scripts/vladder.sh; D=/home/user/build/bench; R=$D/runs; NEW=/home/user/wt-collate/vs
VAN=/home/user/build/probes/vanilla_main.vs; EDGE=/home/user/build/probes/edge_probe.vs
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
for st in "$@"; do case $st in
trace)
  L=$R/after-p8-trace.log; : > $L
  echo "$(ts) pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16) kernel $(sha256sum < $NEW/src/vs/kernel/wasm/kernel.wasm | cut -c1-16)" >> $L
  VS_ROW_TRACE=1 bash $S build van8 $NEW $VAN >> $L 2>&1 || echo "BUILD van8 FAILED" >> $L
  grep -a "VS_ROW_TRACE" $R/build-van8.log | cut -c1-240 >> $L
  VS_F6=0 VS_ROW_TRACE=1 bash $S build van8-f6off $NEW $VAN >> $L 2>&1 || echo "BUILD van8-f6off FAILED" >> $L
  grep -a "VS_ROW_TRACE" $R/build-van8-f6off.log | cut -c1-240 >> $L
  for w in 1 4; do bash $S run van8 $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
  for w in 1 4; do VL_RUN_CAP=60 bash $S run van8-f6off $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
  bash $S ref $D/v500k.txt 1 >> $L 2>&1
  echo "$(ts) TRACE DONE" >> $L ;;
rows)
  L=$R/after-p8-rows.log; : > $L; REPS=${REPS:-3}
  [ -f $D/bin/bstream8.threads.wasm ] || bash $S build bstream8 $NEW $NEW/bench/1brc/bench_stream.vs >> $L 2>&1
  for i in $(seq 1 $REPS); do for d in v500k m5; do for w in 1 4; do
    VL_REP=$i bash $S run van8 $NEW $D/$d.txt $w 250000 phases >> $L 2>&1
    ( cd $D/bin && a=$EPOCHREALTIME; timeout 120 python3 $NEW/term/hosts/wasmtime/vs-mesh bstream8.threads.wasm --workers $w -- $D/$d.txt $w 8388608 phases > $R/bstream8-$d-${w}w.out 2> $R/bstream8-$d-${w}w.err; rc=$?
      echo "$(ts) ROW bstream8-$d-${w}w-r$i wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.3f", b-a}')s rc=$rc hash=$(grep -aE '^\{|^stations=' $R/bstream8-$d-${w}w.out | sha256sum | cut -c1-16) load1=$(cut -d' ' -f1 /proc/loadavg) | $(grep -a 'MAIN' $R/bstream8-$d-${w}w.out | tail -1 | cut -c1-160)" >> $L )
    bash $S ref $D/$d.txt $w >> $L 2>&1
  done; done; done
  echo "$(ts) ROWS DONE" >> $L ;;
edge)
  L=$R/after-p8-edge.log; : > $L
  bash $S build edge8 $NEW $EDGE >> $L 2>&1 || echo "BUILD edge8 FAILED" >> $L
  for w in 1 4; do
    ( cd $D/bin && timeout 120 python3 $NEW/term/hosts/wasmtime/vs-mesh edge8.threads.wasm --workers $w -- > $R/edge8-${w}w.out 2> $R/edge8-${w}w.err; echo "$(ts) EDGE pair8 ${w}w rc=$? pass=$(grep -ac '^PASS' $R/edge8-${w}w.out) fail=$(grep -ac '^FAIL' $R/edge8-${w}w.out) $(grep -a 'RUN-TRIP' $R/edge8-${w}w.out | head -1 | cut -c1-200)" >> $L; grep -a '^FAIL' $R/edge8-${w}w.out | head -4 | cut -c1-240 >> $L; tail -2 $R/edge8-${w}w.err | cut -c1-240 >> $L )
  done
  bash /home/user/build/scripts/xedge.sh van8 $NEW van-base /home/user/atom.broker/vs > $R/xedge8-driver.log 2>&1
  cp $R/xedge.log $R/xedge-van8.log; tail -1 $R/xedge-van8.log >> $L; grep '^DIFFER' $R/xedge-van8.log | cut -c1-220 >> $L
  echo "$(ts) EDGE DONE" >> $L ;;
tests)
  L=$R/after-p8-tests.log; : > $L
  for t in fold_site_test fold_par_test bytewin_d_test file_range_test; do
    a=$EPOCHREALTIME
    ( cd $NEW && timeout 1200 ./bin/vs run test/vs/$t.vs ) > $R/p8-$t.log 2>&1; rc=$?
    echo "$(ts) RUN $t rc=$rc wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.0f", b-a}')s :: $(grep -a 'passed' $R/p8-$t.log | tail -1) · $(grep -ac '^FAIL' $R/p8-$t.log) FAIL lines $(grep -a 'RUN-TRIP' $R/p8-$t.log | head -1 | cut -c1-160)" >> $L
    grep -a '^FAIL' $R/p8-$t.log | head -6 | cut -c1-200 >> $L
  done
  echo "$(ts) TESTS DONE" >> $L ;;
esac; done
