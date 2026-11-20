#!/bin/bash
# calm-gate.sh <max-wait-s> [label] — block until load1 < ${CALM_MAX:-3} on 3 consecutive 20 s samples; prints the load
# it saw. Every 5 min of waiting it appends a line to $RUNLOG (default /workspace/1brc/RUNLOG.md) with load1 and the top
# CPU users, so the wait is never blind. exit 0 calm, 1 timed out (the caller reports the load on every row).
M=${1:-2700}; LB=${2:-calm-gate}; RL=${RUNLOG:-/workspace/1brc/RUNLOG.md}; s=0; w=0
log() { echo "- $(TZ=America/New_York date '+%I:%M %p ET') CALM-GATE [$LB] $*" >> "$RL"; }
log "waiting (load1 $(cut -d' ' -f1 /proc/loadavg), need < ${CALM_MAX:-3} x3, max $([ "$M" = 0 ] && echo indefinite || echo ${M}s))"
while [ $s -lt 3 ]; do L=$(cut -d' ' -f1 /proc/loadavg)
  if awk "BEGIN{exit !($L < ${CALM_MAX:-3})}"; then s=$((s+1)); else s=0; fi
  [ $s -lt 3 ] && { sleep 20; w=$((w+20)); [ $((w % 300)) = 0 ] && log "still waiting ${w}s, load1 $L; top: $(ps -eo pcpu,comm --sort=-pcpu --no-headers | head -4 | awk '{printf "%s %s%%, ",$2,$1}')"; }
  [ "$M" != 0 ] && [ $w -gt $M ] && { log "NOT calm after ${w}s (load1 $L) - fallback, load reported per row"; echo "calm-gate: NOT calm after ${w}s (load1 $L)"; exit 1; }; done
log "calm after ${w}s (load1 $L)"; echo "calm-gate: calm after ${w}s (load1 $L)"
