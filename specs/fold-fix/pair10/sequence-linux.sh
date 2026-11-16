#!/bin/bash
# sequence-linux.sh (parent 9:42 PM): we are the load, so nothing timed overlaps our own builds.
#   1. pair 10 straight through its land (+ its battery) — wait for PAIR7-VERDICT in wvs10/pair10.log
#   (parent 10:10 PM: pair10b goes now, before the timed steps)
#   2. pair9v: speed-gate rerun on the same bytes, then bars-p9v — each behind the calm gate (waits logged to RUNLOG)
#   3. pair10b: FRFOLD scoped core re-mint, link, land, file_range consumer
#   4. pair 10b bars behind the calm gate
set -u; export CALM_WAIT=${CALM_WAIT:-0}   # 0 = wait indefinitely (parent 10:47 PM: no calm=NO rows)
R=/workspace/jobs/vol/1brc; H=$(cd "$(dirname "$0")" && pwd); S9=$H/../pair9; RL=/workspace/1brc/RUNLOG.md
note() { echo "- $(TZ=America/New_York date '+%I:%M %p ET') SEQUENCE $*" >> $RL; }
note "start: waiting for pair 10 verdict"
[ "${SKIP_P10_WAIT:-}" = 1 ] || until grep -q 'PAIR7-VERDICT' $R/wvs10/pair10.log; do sleep 30; done
note "pair 10: $(grep 'PAIR7-VERDICT' $R/wvs10/pair10.log | tail -1 | cut -c1-300)"
[ "${SKIP_P10B:-}" = 1 ] && note "pair10b already landed (SKIP_P10B=1)" || PAIR7_W=$R/wvs10 bash $H/pair10b-frfold-linux.sh > $R/wvs10/pair10b.log 2>&1; note "pair10b: $(tail -1 $R/wvs10/pair10b.log | cut -c1-300)"
grep -q 'PAIR10B-VERDICT: FAILED' $R/wvs10/pair10b.log && note "pair10b failed - its bars will be skipped"
bash $S9/speedgate-rerun.sh > $R/wvs/speedgate-rerun.out 2>&1; note "pair9v speed gate: $(tail -1 $R/wvs/speedgate-rerun.out)"
PAIR7_W=$R/wvs PAIR9_BENCH=$R/w6k/bench6k bash $S9/bars-p9v.sh > $R/wvs/bars-p9v.log 2>&1; note "pair9v bars done ($R/wvs/bars-p9v.log)"
grep -q 'PAIR10B-VERDICT: FAILED' $R/wvs10/pair10b.log || PAIR7_W=$R/wvs10 PFX=10b PAIR9_BENCH=$R/w6k/bench6k bash $S9/bars-p9v.sh > $R/wvs10/bars-p10b.log 2>&1; note "pair 10b bars done ($R/wvs10/bars-p10b.log)"
