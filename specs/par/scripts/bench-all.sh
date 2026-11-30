#!/bin/bash
# bench-all.sh — every timed row behind the calm gate (load1 < 3); a row the gate refuses is SKIPPED, never timed
set -u; R=/workspace/jobs/vol/1brc/wpar; T=$R/tree/vs; cd $R
for d in m5 v500k; do for w in 1 4; do for t in seq_van par_van; do ./run.sh $t $d $w $T; done; done; done
probe() { # probe <tag> <workers> <args...>
  local t=$1 w=$2; shift 2
  $R/cg.sh 1800 | tail -1 | grep -q "^CALM" || { echo "SKIP $t ${w}w (not calm)"; return; }
  ( cd $R/bench/bin && timeout 900 python3 $T/term/hosts/wasmtime/vs-mesh $t.threads.wasm --workers $w -- "$@" > $R/bench/runs/$t-${w}w.out 2>&1 )
  echo "$(TZ=America/New_York date '+%I:%M:%S %p ET') PROBE $t ${w}w rc=$? load1=$(cut -d' ' -f1 /proc/loadavg) | $(tr '\n' ' ' < $R/bench/runs/$t-${w}w.out | cut -c1-300)"
}
for w in 1 4; do for t in seq_collatz par_collatz; do probe $t $w 200000; done; done
for w in 1 4; do for t in seq_lines par_lines; do probe $t $w $R/bench/v500k.txt; done; done
echo BENCH-ALL DONE
