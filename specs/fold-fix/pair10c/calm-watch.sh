#!/bin/bash
# calm-watch.sh (parent 11:31 PM): the 10c battery is SIGSTOPped so the calm gate can clear. Order: pair9v speed gate ->
# bars-p9v -> bars on pair 10c (ready; replaces 10b's in sequence-linux.sh). The battery resumes after the bars, or if
# the gate stays shut 20 min after the pause with our jobs paused.
R=/workspace/jobs/vol/1brc; RL=/workspace/1brc/RUNLOG.md; H=$(cd "$(dirname "$0")" && pwd); P0=$(date +%s)
note() { echo "- $(TZ=America/New_York date '+%I:%M %p ET') CALM-WATCH $*" >> $RL; }
resume() { for p in $(pgrep -f 'wvs10c|pair7-battery-linux'); do kill -CONT $p 2>/dev/null; done; note "battery RESUMED ($1)"; }
resumed=0; cleared=0
while :; do
  if [ $cleared = 0 ] && awk -v t0="$(TZ=America/New_York date -d @$P0 '+%I:%M %p ET')" '1' /dev/null && grep -q 'CALM-GATE \[pair9v-speedgate\] calm after' $RL; then cleared=1; note "gate cleared for the pair9v speed gate"; fi
  if [ $cleared = 0 ] && [ $resumed = 0 ] && [ $(( $(date +%s) - P0 )) -ge 1200 ]; then resume "gate shut 20 min with our jobs paused"; resumed=1; fi
  if grep -q 'SEQUENCE pair9v bars done' $RL; then break; fi
  sleep 20
done
pkill -f sequence-linux.sh; pkill -f 'bars-p9v.sh'; pkill -f calm-gate.sh   # sequence's next step is 10b's bars: 10c's replace them
note "pair9v bars done -> bars on pair 10c (replacing 10b's)"
PAIR7_W=$R/wvs10c PFX=10c PAIR9_BENCH=$R/w6k/bench6k CALM_WAIT=0 bash $H/../pair9/bars-p9v.sh > $R/wvs10c/bars-p10c.log 2>&1
note "pair 10c bars done ($R/wvs10c/bars-p10c.log)"
[ $resumed = 0 ] && resume "bars finished"
