#!/bin/bash
# calm-gate.sh <max-wait-s> — block until load1 < ${CALM_MAX:-3} on 3 consecutive 20 s samples; prints the load it saw.
# exit 0 calm, 1 timed out (caller decides on the fallback and reports the load on every row).
M=${1:-2700}; s=0; w=0; while [ $s -lt 3 ]; do L=$(cut -d' ' -f1 /proc/loadavg)
  if awk "BEGIN{exit !($L < ${CALM_MAX:-3})}"; then s=$((s+1)); else s=0; fi
  [ $s -lt 3 ] && { sleep 20; w=$((w+20)); }; [ $w -gt $M ] && { echo "calm-gate: NOT calm after ${w}s (load1 $L)"; exit 1; }; done
echo "calm-gate: calm after ${w}s (load1 $L)"
