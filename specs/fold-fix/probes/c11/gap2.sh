#!/usr/bin/env bash
# gap table: vanilla_main fold-ms, default vs VS_F6=0, at 1 and 4 workers, R runs each, load beside each
cd "$(dirname "$0")/../../../.." && export VS_MESH_PREOPEN="$PWD"
P=${P:-specs/fold-fix/probes/vanilla_main.vs}
F=${F:-.work/a/v500k.txt}
R=${R:-3}
for r in $(seq 1 "$R"); do
  for w in 1 4; do
    for mode in default f6off; do
      ld=$(cut -d' ' -f1 /proc/loadavg)
      t0=$(date +%s.%N)
      if [ $mode = default ]; then out=$(bin/vs mesh "$P" --workers $w -- $F 20000 phases 2>&1 | tail -1)
      else out=$(VS_F6=0 bin/vs mesh "$P" --workers $w -- $F 20000 phases 2>&1 | tail -1); fi
      t1=$(date +%s.%N)
      echo "run $r w $w $mode load $ld wall $(echo "$t1 - $t0" | bc) :: $out"
    done
  done
done
