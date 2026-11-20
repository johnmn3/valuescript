#!/bin/bash
# bars-p9v.sh — pair 9 PORT check on grok/1brc-fold-fix: build van9v/bs9v with the wvs pair, compare the program wasm
# with pair 9's (w6k/bench6k), then m5 + v500k at 1w/4w, every hash against cfast's. Inputs must be the pinned real
# files (setup-wvs.sh places + verifies them). Timed rows wait for calm (calm-gate.sh); load1 is printed on every row.
set -u; W=${PAIR7_W:-/workspace/jobs/vol/1brc/wvs}; V=$W/tree/vs; H=$(cd "$(dirname "$0")" && pwd)
export PAIR7_BENCH=$W/bench VL_RUN_CAP=600 VL_COMPILE_CAP=900; B=$PAIR7_BENCH; LAD=$H/../pair7/pair7-ladder.sh; PR=$H/../probes
O=${PAIR9_BENCH:-/workspace/jobs/vol/1brc/w6k/bench6k}/bin; REPS=${REPS:-3}; P=${PFX:-9v}
for f in v500k.txt:384cedfe m5.txt:d28af308 cfast:6d35feb5; do n=${f%%:*}; [ -L $B/$n ] && { echo "FAIL $n is a symlink"; exit 1; }
  [ "$(sha256sum < $B/$n | cut -c1-8)" = "${f##*:}" ] || { echo "FAIL $n not the pinned ${f##*:}"; exit 1; }; done
echo "inputs pinned: v500k 384cedfe m5 d28af308 cfast 6d35feb5 · pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm|cut -c1-16)"
[ -f $B/bin/van$P.threads.wasm ] || bash $LAD build van$P $V $PR/vanilla_main.vs
[ -f $B/bin/bs$P.threads.wasm ] || bash $LAD build bs$P $V $V/bench/1brc/bench_stream.vs
for p in van bs; do echo "PROGRAM $p: pair9 $(sha256sum < $O/${p}9.threads.wasm 2>/dev/null|cut -c1-16) this $(sha256sum < $B/bin/$p$P.threads.wasm|cut -c1-16)"; done
bash $H/calm-gate.sh ${CALM_WAIT:-2700} bars-$P
for r in $(seq 1 $REPS); do for d in m5 v500k; do for w in 1 4; do
  echo "load1=$(cut -d' ' -f1 /proc/loadavg) rep=$r"
  VL_REP=$r bash $LAD ref $B/$d.txt $w
  VL_REP=$r bash $LAD run van$P $V $B/$d.txt $w 250000 phases
  VL_REP=$r bash $LAD run bs$P $V $B/$d.txt $w $w 8388608 phases
done; done; done
echo DONE
