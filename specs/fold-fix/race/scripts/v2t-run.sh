#!/usr/bin/env bash
# instrumented hand program: phase timers and the units-per-worker / block-size knobs
set -u -o pipefail
S=/home/user/build/scripts/vladder.sh; D=/home/user/build/bench; R=$D/runs; NEW=/home/user/wt-collate/vs
L=$R/v2t.log; : > $L
bash $S build v2t $NEW /home/user/build/race/proto/vanilla_v2t.vs >> $L 2>&1
run(){ d=$1; w=$2; km=$3; bs=$4
  ( cd $D/bin && a=$EPOCHREALTIME; timeout 120 python3 $NEW/term/hosts/wasmtime/vs-mesh v2t.threads.wasm --workers $w -- $D/$d.txt 250000 phases $km $bs > $R/v2t.out 2> $R/v2t.err; rc=$?
    echo "ROW $d ${w}w km=$km bs=$bs wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.3f", b-a}') rc=$rc hash=$(grep -aE '^\{|^stations=' $R/v2t.out | sha256sum | cut -c1-16) | $(grep -a '^ROWT' $R/v2t.out | cut -c1-140) | $(grep -a '^MAIN' $R/v2t.out | cut -c1-110)" >> $L )
}
run v500k 1 2 1048576; run v500k 1 2 1048576
for km in 1 2; do for bs in 262144 1048576 8388608; do
  run m5 1 $km $bs; run m5 4 $km $bs; run m5 4 $km $bs
done; done
run v500k 4 1 1048576; run v500k 4 2 1048576
echo DONE >> $L
