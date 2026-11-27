#!/bin/bash
# calm gate: wait (with visible output) until load1 < 3, max $1 s (default 900)
lim=${1:-900}; t=0
while :; do L=$(cut -d' ' -f1 /proc/loadavg); awk "BEGIN{exit !($L < 3)}" && { echo "CALM load1=$L"; exit 0; }
  [ $t -ge $lim ] && { echo "NOT-CALM load1=$L after ${t}s"; exit 1; }; echo "wait load1=$L"; sleep 15; t=$((t+15)); done
