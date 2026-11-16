#!/bin/bash
# stress.sh <tag> <vs-tree> <n> <workers> <chunk> [prog=race3.vs] [mode=idx]: race3 probe n times; a run is BAD when any
# chunk's (reduce + (map count lines)) differs before/after its own parallel pass, or the run traps
tag=$1; V=$2; n=$3; w=$4; ch=$5; prog=${6:-race3.vs}; mode=${7:-idx}
export PAIR7_BENCH=/workspace/jobs/vol/1brc/diag/race/bench VL_RUN_CAP=600
L=/workspace/1brc/repo/specs/fold-fix/pair7/pair7-ladder.sh; F=/workspace/1brc/w/pair7-delta/bench/m5.txt
[ -f $PAIR7_BENCH/bin/$tag.threads.wasm ] || bash $L build $tag $V /workspace/jobs/vol/1brc/diag/race/$prog | tail -1
bad=0; trap_=0
for i in $(seq 1 $n); do
  line=$(VL_REP=s$w-$ch-$i bash $L run $tag $V $F $w $ch $mode | head -1)
  o=$PAIR7_BENCH/runs/$tag-m5-${w}w-rs$w-$ch-$i.out
  m=$(awk '/^CHUNK/{gsub(/[\[\]]/,""); if($3!=$4) b++} END{print b+0}' $o)
  rc=$(echo "$line" | grep -o 'rc=[0-9]*')
  [ "$rc" = rc=0 ] || trap_=$((trap_+1)); [ "$m" = 0 ] || bad=$((bad+1))
  echo "run $i $rc mismatched-chunks=$m $(echo "$line" | grep -o 'wall=[0-9.]*s')"
done
echo "STRESS $tag w=$w chunk=$ch n=$n: corrupt-runs $bad, non-zero-rc $trap_"
