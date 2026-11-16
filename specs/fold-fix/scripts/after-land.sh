#!/usr/bin/env bash
# after-land.sh <stage>...   measurements on the landed pair (wt-collate) against the stock pair (atom.broker checkout)
#   probe    build vanilla + the edge probe with the NEW pair; edge at 1w/4w; vanilla 500k at 1w/4w (hash vs cfast)
#   ladder   REPS alternating rounds: cfast / base / new × v500k, m5 × 1w, 4w   (chunk 250000, phases)
#   tests    vs test over the fold's named tests on the new pair
# Everything logs to /home/user/build/bench/runs/after-<stage>.log (one line per row: the progress signal).
set -u -o pipefail
S=/home/user/build/scripts/vladder.sh; D=/home/user/build/bench; R=$D/runs
NEW=/home/user/wt-collate/vs; BASE=/home/user/atom.broker/vs
VAN=/home/user/build/probes/vanilla_main.vs; EDGE=/home/user/build/probes/edge_probe.vs
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
for st in "$@"; do case $st in
probe)
  L=$R/after-probe.log; : > $L
  echo "$(ts) new pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16) kernel $(sha256sum < $NEW/src/vs/kernel/wasm/kernel.wasm | cut -c1-16)" >> $L
  bash $S build van-new $NEW $VAN >> $L 2>&1 || { echo "BUILD van-new FAILED" >> $L; }
  bash $S build edge-new $NEW $EDGE >> $L 2>&1 || { echo "BUILD edge-new FAILED" >> $L; }
  # the same pair with the fold walk off (VS_F6=0: the form as written), and the aggregation walk's verdicts
  VS_F6=0 bash $S build van-new-f6off $NEW $VAN >> $L 2>&1 || { echo "BUILD van-new-f6off FAILED" >> $L; }
  VS_F5_TRACE=1 bash $S build van-new-trace $NEW $VAN >> $L 2>&1; grep -a "F5\|agg\|AGG" $R/build-van-new-trace.log | head -12 | cut -c1-400 >> $L
  for w in 1 4; do
    ( cd $D/bin && timeout 120 python3 $NEW/term/hosts/wasmtime/vs-mesh edge-new.threads.wasm --workers $w -- > $R/edge-new-${w}w.out 2> $R/edge-new-${w}w.err; echo "$(ts) EDGE new ${w}w rc=$? pass=$(grep -ac '^PASS' $R/edge-new-${w}w.out) $(grep -a '^EDGE' $R/edge-new-${w}w.out)" >> $L; grep -a '^FAIL' $R/edge-new-${w}w.out | head -6 | cut -c1-300 >> $L; tail -2 $R/edge-new-${w}w.err | cut -c1-300 >> $L )
  done
  for w in 1 4; do bash $S run van-new $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
  for w in 1 4; do bash $S run van-new-f6off $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
  # the same file in 20,000-line chunks (25 chunks: every worker busy)
  for w in 1 4; do VL_REP=c20k bash $S run van-new $NEW $D/v500k.txt $w 20000 phases >> $L 2>&1; done
  for w in 4; do VL_REP=c20k bash $S run van-new-f6off $NEW $D/v500k.txt $w 20000 phases >> $L 2>&1; done
  for t in fold_site_test fold_par_test; do
    ( cd /home/user/wt-collate/vs && timeout 300 ./bin/vs run test/vs/$t.vs ) > $R/run2-$t.log 2>&1
    echo "$(ts) RUN $t :: $(grep -a 'passed' $R/run2-$t.log | tail -1) $(grep -ac '^FAIL' $R/run2-$t.log) FAIL lines" >> $L
    grep -a '^FAIL' $R/run2-$t.log | cut -c1-160 >> $L
  done
  # the hinted reduce under the mesh: the dispatch counters at 1 and 4 workers
  bash $S build hint-new $NEW /home/user/build/bench/hint/hint_probe.vs >> $L 2>&1
  for w in 1 4; do ( cd $D/bin && timeout 60 python3 $NEW/term/hosts/wasmtime/vs-mesh hint-new.threads.wasm --workers $w -- 2>&1 | grep -a 'HINT\|trap\|rror' | sed "s/^/${w}w /" | cut -c1-200 >> $L ); done
  bash $S ref $D/v500k.txt 1 >> $L 2>&1
  ;;
ladder)
  L=$R/after-ladder.log; : > $L; REPS=${REPS:-3}
  for i in $(seq 1 $REPS); do
    for d in v500k m5; do for w in 1 4; do
      if [ $((i % 2)) = 1 ]; then order="ref base new"; else order="new base ref"; fi
      for p in $order; do case $p in
        ref)  bash $S ref $D/$d.txt $w >> $L 2>&1 ;;
        base) VL_REP=$i VL_RUN_CAP=${VL_RUN_CAP:-300} bash $S run van-base $BASE $D/$d.txt $w 250000 phases >> $L 2>&1 ;;
        new)  VL_REP=$i VL_RUN_CAP=${VL_RUN_CAP:-300} bash $S run van-new  $NEW  $D/$d.txt $w 250000 phases >> $L 2>&1
              [ "${WITH_F6OFF:-1}" = 1 ] && VL_REP=$i VL_RUN_CAP=${VL_RUN_CAP:-300} bash $S run van-new-f6off $NEW $D/$d.txt $w 250000 phases >> $L 2>&1 ;;
      esac; done
    done; done
  done
  echo "$(ts) LADDER DONE" >> $L
  ;;
quick)
  # the first look at a landed pair: slurp's own answer, the diagnostic variants (text read by wasi/path-read, every
  # other line main's), the fold walk off beside them, then the two fold test files
  L=$R/after-quick.log; : > $L
  echo "$(ts) new pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) core $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)" >> $L
  ( cd $NEW && timeout 60 ./bin/vs -e '(println "SLURP" (count (slurp "/home/user/build/bench/edge/e1.txt")))' ) > $R/quick-slurp.out 2>&1; echo "$(ts) slurp probe rc=$? :: $(tail -2 $R/quick-slurp.out | tr '\n' ' ' | cut -c1-300)" >> $L
  bash $S build van-diag $NEW /home/user/build/probes/vanilla_diag.vs >> $L 2>&1
  bash $S build edge-diag $NEW /home/user/build/probes/edge_diag.vs >> $L 2>&1
  VS_F6=0 bash $S build van-diag-f6off $NEW /home/user/build/probes/vanilla_diag.vs >> $L 2>&1
  for w in 1 4; do
    ( cd $D/bin && timeout 120 python3 $NEW/term/hosts/wasmtime/vs-mesh edge-diag.threads.wasm --workers $w -- > $R/edge-diag-${w}w.out 2> $R/edge-diag-${w}w.err; echo "$(ts) EDGE diag ${w}w rc=$? pass=$(grep -ac '^PASS' $R/edge-diag-${w}w.out) $(grep -a '^EDGE' $R/edge-diag-${w}w.out)" >> $L; grep -a '^FAIL' $R/edge-diag-${w}w.out | head -6 | cut -c1-300 >> $L; tail -2 $R/edge-diag-${w}w.err | cut -c1-300 >> $L )
  done
  for w in 1 4; do bash $S run van-diag $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
  for w in 1 4; do bash $S run van-diag-f6off $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
  for w in 1 4; do bash $S run van-diag $NEW $D/m5.txt $w 250000 phases >> $L 2>&1; done
  for t in fold_site_test fold_par_test; do
    a=$EPOCHREALTIME
    ( cd /home/user/wt-collate && VS_TEST_TIMEOUT=900 timeout ${TEST_CAP:-600} vs/bin/vs test "$t" ) > $R/test-$t.log 2>&1; rc=$?
    echo "$(ts) TEST $t rc=$rc wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.0f", b-a}')s :: $(grep -a 'VS-TEST\|passed\|failed' $R/test-$t.log | tail -1 | cut -c1-200)" >> $L
  done
  echo "$(ts) QUICK DONE" >> $L
  ;;
ladder2)
  # the closing rows on a quiet box: cfast, the stock pair, the new pair with the fold walk on and off
  L=$R/after-ladder2.log; : > $L; REPS=${REPS:-2}
  echo "$(ts) load1 $(cut -d' ' -f1 /proc/loadavg) · new pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · stock pair $(sha256sum < $BASE/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)" >> $L
  for i in $(seq 1 $REPS); do
    for c in 250000 20000; do for w in 1 4; do
      if [ $((i % 2)) = 1 ]; then order="ref base new off"; else order="off new base ref"; fi
      for p in $order; do case $p in
        ref)  [ $c = 250000 ] && bash $S ref $D/v500k.txt $w >> $L 2>&1 ;;
        base) VL_REP=c$c-r$i bash $S run van-base $BASE $D/v500k.txt $w $c phases >> $L 2>&1 ;;
        new)  VL_REP=c$c-r$i bash $S run van-new $NEW $D/v500k.txt $w $c phases >> $L 2>&1 ;;
        off)  VL_REP=c$c-r$i bash $S run van-new-f6off $NEW $D/v500k.txt $w $c phases >> $L 2>&1 ;;
      esac; done
    done; done
  done
  # 5M rows: the stock pair at 1 and 4 workers; the new pair once (its split row is known to trap at this size)
  for w in 1 4; do bash $S ref $D/m5.txt $w >> $L 2>&1; VL_REP=m5 VL_RUN_CAP=400 bash $S run van-base $BASE $D/m5.txt $w 250000 phases >> $L 2>&1; done
  VL_REP=m5 VL_RUN_CAP=400 bash $S run van-new $NEW $D/m5.txt 4 250000 phases >> $L 2>&1
  echo "$(ts) LADDER2 DONE" >> $L
  ;;
tests)
  L=$R/after-tests.log; : > $L
  for t in ${TESTS:-fold_par_test fold_engine_reduced_test fold_fusion_test line_range_seq_test pscr_agg_test agg_stage_splice_test agg_splice_barrier_test file_range_test}; do
    a=$EPOCHREALTIME
    ( cd /home/user/wt-collate && VS_TEST_TIMEOUT=900 timeout ${TEST_CAP:-900} vs/bin/vs test "$t" ) > $R/test-$t.log 2>&1; rc=$?
    echo "$(ts) TEST $t rc=$rc wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.0f", b-a}')s :: $(grep -a 'VS-TEST\|passed\|failed' $R/test-$t.log | tail -1 | cut -c1-200)" >> $L
  done
  echo "$(ts) TESTS DONE" >> $L
  ;;
b5)
  # build 5's own rows: 5M rows on the new pair (walk on at 1 and 4 workers, walk off at 4); the VS_F5=0 compile; the
  # tests the change list names, by `vs run`; the line arm under VS_F6_LINES=1 with VS_F4 unset and 0 (measurement only)
  L=$R/after-b5.log; : > $L
  echo "$(ts) new pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) load1 $(cut -d' ' -f1 /proc/loadavg)" >> $L
  for w in 1 4; do VL_REP=m5 VL_RUN_CAP=400 bash $S run van-new $NEW $D/m5.txt $w 250000 phases >> $L 2>&1; done
  VL_REP=m5 VL_RUN_CAP=400 bash $S run van-new-f6off $NEW $D/m5.txt 4 250000 phases >> $L 2>&1
  ( cd $NEW && VS_F5=0 VS_COMPILE_CACHE=0 timeout 120 ./bin/vs compile $VAN -o $D/bin/van-f5off.wasm ) > $R/build-van-f5off.log 2>&1; echo "$(ts) VS_F5=0 compile rc=$? :: $(tail -1 $R/build-van-f5off.log | cut -c1-120)" >> $L
  for t in ${B5_TESTS:-split_lines_contract_test pscr_agg_test agg_stage_splice_test agg_splice_barrier_test fold_engine_reduced_test fold_fusion_test clojure_string_test}; do
    ( cd $NEW && timeout 300 ./bin/vs run test/vs/$t.vs ) > $R/run5-$t.log 2>&1
    echo "$(ts) RUN $t rc=$? :: $(grep -a 'passed' $R/run5-$t.log | tail -1) $(grep -ac '^FAIL' $R/run5-$t.log) FAIL lines $(tail -1 $R/run5-$t.log | cut -c1-100)" >> $L
  done
  VS_F6_LINES=1 bash $S build van-lines $NEW $VAN >> $L 2>&1
  VS_F6_LINES=1 VS_F4=0 bash $S build van-lines-f4off $NEW $VAN >> $L 2>&1
  for t in van-lines van-lines-f4off; do for w in 1 4; do VL_REP=c20k VL_RUN_CAP=200 bash $S run $t $NEW $D/v500k.txt $w 20000 phases >> $L 2>&1; done; done
  echo "$(ts) B5 DONE" >> $L
  ;;
basetests)
  # the same tests on another tree's pair (NEWT=<vs tree>), the baseline for a build's own test rows
  L=$R/after-basetests.log; : > $L; NT=${NEWT:-/home/user/vs-p4/vs}
  echo "$(ts) pair $(sha256sum < $NT/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)" >> $L
  for t in ${B5_TESTS:-split_lines_contract_test pscr_agg_test agg_stage_splice_test agg_splice_barrier_test fold_engine_reduced_test fold_fusion_test clojure_string_test}; do
    ( cd $NT && timeout 300 ./bin/vs run test/vs/$t.vs ) > $R/runbase-$t.log 2>&1
    echo "$(ts) RUN $t rc=$? :: $(grep -a 'passed' $R/runbase-$t.log | tail -1) $(grep -ac '^FAIL' $R/runbase-$t.log) FAIL lines $(tail -1 $R/runbase-$t.log | cut -c1-100)" >> $L
  done
  echo "$(ts) BASETESTS DONE" >> $L
  ;;
vt)
  # the target prototype (probes/vanilla_target.vs: NOT a compiler result) and the hand-tuned bench_stream beside
  # vanilla on the new pair, quiet box: 500k and 5M rows, 1 and 4 workers
  L=$R/after-vt.log; : > $L
  echo "$(ts) new pair $(sha256sum < $NEW/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) load1 $(cut -d' ' -f1 /proc/loadavg)" >> $L
  bash $S build vtarget-new $NEW /home/user/build/probes/vanilla_target.vs >> $L 2>&1
  bash $S build bstream-new $NEW $BASE/bench/1brc/bench_stream.vs >> $L 2>&1
  for i in 1 2; do
    for w in 1 4; do VL_REP=c250000-r$i bash $S run vtarget-new $NEW $D/v500k.txt $w 250000 phases >> $L 2>&1; done
    for c in 250000 1250000; do for w in 1 4; do VL_REP=c$c-r$i bash $S run vtarget-new $NEW $D/m5.txt $w $c phases >> $L 2>&1; done; done
    for d in v500k m5; do for w in 1 4; do
      a=$EPOCHREALTIME; ( cd $D/bin && timeout 60 python3 $NEW/term/hosts/wasmtime/vs-mesh bstream-new.threads.wasm --workers $w -- $D/$d.txt $w 8388608 phases > $R/bstream-new-$d-${w}w.out 2> $R/bstream-new-$d-${w}w.err ); rc=$?
      echo "$(ts) ROW bstream-new-$d-${w}w-r$i wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.3f", b-a}')s rc=$rc hash=$(grep -aE '^\{|^stations=' $R/bstream-new-$d-${w}w.out | sha256sum | cut -c1-16) | $(grep -a '^MAIN' $R/bstream-new-$d-${w}w.out | cut -c1-140)" >> $L
      bash $S ref $D/$d.txt $w >> $L 2>&1
    done; done
  done
  echo "$(ts) VT DONE" >> $L
  ;;
esac; done
