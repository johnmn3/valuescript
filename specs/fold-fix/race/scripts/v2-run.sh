#!/usr/bin/env bash
# v2-run.sh <tag> [reps]   the hand program <tag> on pair 7: 500k and 5M × 1w, 4w, with cfast and bench_stream beside it
set -u -o pipefail
S=/home/user/build/scripts/vladder.sh; D=/home/user/build/bench; R=$D/runs; NEW=/home/user/wt-collate/vs
tag=$1; reps=${2:-2}; L=$R/v2-$tag.log; : > $L; bash $S build $tag $NEW /home/user/build/race/proto/vanilla_$tag.vs >> $L 2>&1
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
echo "$(ts) START $tag load1=$(cut -d' ' -f1 /proc/loadavg)" >> $L
[ -f $D/bin/bstream7.threads.wasm ] || bash $S build bstream7 $NEW $NEW/bench/1brc/bench_stream.vs >> $L 2>&1
for i in $(seq 1 $reps); do
  for d in v500k m5; do for w in 1 4; do
    VL_REP=$i bash $S run $tag $NEW $D/$d.txt $w 250000 phases >> $L 2>&1
    ( cd $D/bin && a=$EPOCHREALTIME; timeout 120 python3 $NEW/term/hosts/wasmtime/vs-mesh bstream7.threads.wasm --workers $w -- $D/$d.txt $w 8388608 phases > $R/bstream7-$d-${w}w.out 2> $R/bstream7-$d-${w}w.err; rc=$?
      echo "$(ts) ROW bstream7-$d-${w}w-r$i wall=$(awk -v a="$a" -v b="$EPOCHREALTIME" 'BEGIN{printf "%.3f", b-a}')s rc=$rc hash=$(grep -aE '^\{|^stations=' $R/bstream7-$d-${w}w.out | sha256sum | cut -c1-16) | $(grep -a 'TOTAL\|MAIN\|ms' $R/bstream7-$d-${w}w.out | tail -2 | tr '\n' ' ' | cut -c1-200)" >> $L )
    bash $S ref $D/$d.txt $w >> $L 2>&1
  done; done
done
echo "$(ts) DONE $tag" >> $L
