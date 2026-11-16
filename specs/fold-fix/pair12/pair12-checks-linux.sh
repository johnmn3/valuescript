#!/bin/bash
# pair12-checks-linux.sh — after pair 12 lands (w12; pair10c-checks with its paths): (1) idiomatic_fold on the PINNED v500k at 1w/4w vs cfast,
# (2) the battery standalone on the banked pair, (3) the race check: vanilla m5 at 4 workers ×10, every hash = cfast's.
# nice 10 by the caller; correctness rows (no bar timing).
set -u; R=/workspace/jobs/vol/1brc; W=${PAIR7_W:-$R/w12}; D=$W/pair12-delta; V=$W/tree/vs; H=$(cd "$(dirname "$0")" && pwd)
LAD=$H/../pair7/pair7-ladder.sh; PR=$H/../probes; export PAIR7_BENCH=$W/bench VL_RUN_CAP=600 VL_COMPILE_CAP=900; B=$PAIR7_BENCH
echo "pair: $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) kernel $(sha256sum < $V/src/vs/kernel/wasm/kernel.wasm | cut -c1-16)"
echo "== (1) idiomatic_fold, pinned v500k"
bash $LAD build idio12 $V $V/bench/1brc/idiomatic_1brc_fold.vs | tail -1
for w in 1 4; do bash $LAD ref $B/v500k.txt $w | tail -1; bash $LAD run idio12 $V $B/v500k.txt $w | tail -1; done
rh=$(grep -aE '^\{|^stations=' $B/runs/cfast-v500k-1w.out 2>/dev/null | sha256sum | cut -c1-16); echo "battery-style cfast ref hash (^{|^stations=): $rh"
for w in 1 4; do echo "idio12-v500k-${w}w out hash (battery-style): $(grep -aE '^\{|^stations=' $B/runs/idio12-v500k-${w}w.out 2>/dev/null | sha256sum | cut -c1-16) · out bytes $(wc -c < $B/runs/idio12-v500k-${w}w.out 2>/dev/null)"; done
echo "== (3) race: vanilla m5 4w x10"
bash $LAD build van12r $V $PR/vanilla_main.vs | tail -1
for r in $(seq 1 10); do VL_REP=race$r bash $LAD run van12r $V $B/m5.txt 4 250000 phases | grep ROW | cut -c1-150; done
echo "== (2) battery"
# the battery's ladder row compares against the pair-6 baseline tree at $D/base-tree (the pair drivers make it pre-splice);
# a standalone pair dir has none -> "ladder vanilla build-or-cfast failed" (11:15 PM). A REAL copy of pair 10's baseline,
# never a symlink: the ctime consumer cp -a's base-tree and installs pair 6 into the copy (a symlink would be written through).
[ -d "$D/base-tree/vs" ] || { cp -a "$R/wvs10/pair10-delta/base-tree" "$D/base-tree" || { echo "FAIL base-tree copy"; exit 1; }; }
# the "-original" consumers run the pre-rewrite tests from $D/orig-tests (the driver saves them pre-splice); without them
# run_orig_test silently ran the REWRITTEN test (10c first battery: fold_par-original 68/0, agg-original 28/0 "fails")
[ -d "$D/orig-tests" ] || cp -a "$R/wvs10/pair10-delta/orig-tests" "$D/orig-tests" || { echo "FAIL orig-tests copy"; exit 1; }
echo "base-tree: builder $(sha256sum < $D/base-tree/vs/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) (pair 6K baseline)"
PAIR7_W=$W PAIR7_D=$D PAIR7_INPUTS=$W/bench bash $H/../pair7/pair7-battery-linux.sh 2>&1 | grep -E 'CONSUMER|VERDICT|CONSUMERS'
echo CHECKS-DONE
