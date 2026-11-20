#!/bin/bash
# bars11-after.sh — pair 11's bars, queued behind calm-watch.sh (p9v, then 10c) without restarting it: waits for
# calm-watch to exit, then bars-p9v.sh over w11 (PFX=11) behind the same indefinite calm gate. Logs to RUNLOG.
R=/workspace/jobs/vol/1brc; RL=/workspace/1brc/RUNLOG.md; H=$(cd "$(dirname "$0")" && pwd)
note() { echo "- $(TZ=America/New_York date '+%I:%M %p ET') BARS11 $*" >> $RL; }
note "queued behind calm-watch.sh (pid $(pgrep -f calm-watch.sh | head -1))"
while pgrep -f calm-watch.sh >/dev/null; do sleep 30; done
note "calm-watch done; pair 11 bars start (calm gate indefinite)"
CALM_WAIT=0 PAIR7_W=$R/w11 PFX=11 PAIR9_BENCH=$R/w6k/bench6k bash $H/../pair9/bars-p9v.sh > $R/w11/bars-p11.log 2>&1
note "pair 11 bars done rc=$? ($R/w11/bars-p11.log): $(grep -c ROW $R/w11/bars-p11.log) rows"
