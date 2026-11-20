#!/bin/bash
# VSF probe bar table (race-nk 2026-11-17): flatp (hand-written stage-2 output) vs vanilla as written vs cfast,
# NK1 inputs, interleaved best of 9; repeat table (fold store on), then cold (VS_MESH_FOLD=0).
W=/home/user/w; B=/home/user/valuescript; V=$W/bench/v500k.txt; M=$W/bench/m5.txt; T=$B/specs/fold-fix/race-nk/tools/bars.py
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
OUT=$B/specs/fold-fix/race-nk/flat/probe
ROWS=()
for d in "v500k|$V" "m5|$M"; do n=${d%%|*}; f=${d#*|}
  for w in 1 4; do
    ROWS+=("flatp-$n-${w}w|$w|$f|vs:$B:flatp|250000 phases" "vanilla-$n-${w}w|$w|$f|vs:$B:vanilla_stream|250000 phases" "cfast-$n-${w}w|$w|$f|cfast")
  done
done
echo "repeat (fold store on) $(TZ=America/New_York date '+%Y-%m-%d %-I:%M %p ET') load1 $(cut -d' ' -f1 /proc/loadavg)" > $OUT/bars-repeat.txt
python3 $T 9 "${ROWS[@]}" >> $OUT/bars-repeat.txt 2>&1
echo "cold (VS_MESH_FOLD=0) $(TZ=America/New_York date '+%Y-%m-%d %-I:%M %p ET') load1 $(cut -d' ' -f1 /proc/loadavg)" > $OUT/bars-cold.txt
VS_MESH_FOLD=0 python3 $T 9 "${ROWS[@]}" >> $OUT/bars-cold.txt 2>&1
echo DONE
