#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
cd $S/t5
for p in ${FS_PROGS:-fs_helper fs_nth fs_f64 fs_kw fs_box1}; do
  CM_INLINE=0 $S/bin/cm.sh $S/t5 $p 1
  echo "== fuelprof $p"
  python3 -I $S/bin/fuelprof.py $p.wasm ${FS_SAMPLES:-32} 0.2 0.95
done
