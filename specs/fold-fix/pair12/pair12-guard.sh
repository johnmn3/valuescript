#!/bin/bash
# pair12-guard.sh (pair11-guard.sh for w12; the running pair-11 guard is left as it is) (John 12:10 AM: "SIGSTOP your jobs whenever calm-watch's gate gets close (load1 < 4)"). Every pair-11 job
# runs under /workspace/jobs/vol/1brc/w11 (its args carry that path). While calm-watch.sh lives:
#   load1 < 4                                   -> STOPPED (the gate's window)
#   stopped and load1 > 5 for 2 min (8 samples)  -> CONTINUED (parent 12:26 AM: symmetric, never parked indefinitely)
# calm-watch gone -> CONTINUED, exit. Every transition is a RUNLOG line.
RL=/workspace/1brc/RUNLOG.md; M=/workspace/jobs/vol/1brc/w12; st=run; hi=0
note() { echo "- $(TZ=America/New_York date '+%I:%M %p ET') PAIR12-GUARD $*" >> $RL; }
ours() { pgrep -f "$M" | grep -v "^$$\$"; }
sig() { for p in $(ours); do [ "$(ps -o comm= -p $p)" = pair11-guard.sh ] && continue; kill -$1 $p 2>/dev/null; done; }
while :; do
  if ! pgrep -f calm-watch.sh >/dev/null; then [ $st = stop ] && sig CONT && note "calm-watch done -> pair 12 continued"; exit 0; fi
  L=$(cut -d' ' -f1 /proc/loadavg)
  if awk "BEGIN{exit !($L < 4)}"; then hi=0; [ $st = run ] && { sig STOP; st=stop; note "pair 12 -> stop (load1 $L < 4: the gate's window)"; }
  elif awk "BEGIN{exit !($L > 5)}"; then hi=$((hi+1)); [ $st = stop ] && [ $hi -ge 8 ] && { sig CONT; st=run; note "pair 12 -> run (load1 > 5 for 2 min: $L)"; }
  else hi=0; fi
  [ $st = stop ] && sig STOP   # children spawned since stay parked
  sleep 15
done
