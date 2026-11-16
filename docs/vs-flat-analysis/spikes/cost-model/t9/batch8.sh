#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
$S/bin/cm.sh $S/t9 keep 3
cd $S/t9
for p in fs_keep fs_onebox fs_proto; do
  CM_INLINE=0 $S/bin/cm.sh $S/t9 $p 1
  echo "== fuelprof $p"
  python3 -I $S/bin/fuelprof.py $p.wasm 32 0.2 0.95
done
