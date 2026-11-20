#!/bin/bash
# regress10.sh <tag> <vs-tree> [n=10] [file=m5]: vanilla_main 4w over the pinned m5 n times; every run must hash 3499125e058dcd12
tag=$1; V=$2; n=${3:-10}; F=${4:-/workspace/1brc/w/pair7-delta/bench/m5.txt}
export PAIR7_BENCH=/workspace/jobs/vol/1brc/diag/race/bench VL_RUN_CAP=600
L=/workspace/1brc/repo/specs/fold-fix/pair7/pair7-ladder.sh
[ -f $PAIR7_BENCH/bin/$tag.threads.wasm ] || bash $L build $tag $V /workspace/jobs/vol/1brc/w6k/tree/specs/fold-fix/probes/vanilla_main.vs | tail -1
ok=0
for i in $(seq 1 $n); do
  line=$(VL_REP=g$i bash $L run $tag $V $F 4 250000 phases | head -1)
  h=$(echo "$line" | grep -o 'hash=[0-9a-f]*' | cut -d= -f2)
  [ "$h" = 3499125e058dcd12 ] && ok=$((ok+1))
  echo "$line" | cut -c1-200
done
echo "REGRESS10 $tag: $ok/$n runs hash 3499125e058dcd12"
