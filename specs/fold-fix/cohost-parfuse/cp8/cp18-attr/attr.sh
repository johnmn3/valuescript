#!/bin/bash
# attr.sh: aget-only and aset-only loops, 5M steps, compiled + run by CP17 (installed) and the CP18 candidate (link/land), alternating x3
T=/home/user/valuescript/.claude/worktrees/lane-land; K=$T/src/vs/kernel/wasm; N=/home/user/w/cp18/link/land; cd /home/user/w/cp18/attr
echo "load $(cut -d' ' -f1-3 /proc/loadavg) $(TZ=America/New_York date +%r) ET"
for p in ag as; do for r in 1 2 3; do for pair in cp17 cp18; do
  if [ $pair = cp17 ]; then B=$K; else B=$N; fi
  out=$(VS_WORKERS=1 VALUESCRIPT_PATH=$B/valuescript.wasm VALUESCRIPT_CORE_PATH=$B/valuescript-core.wasm timeout 600 $T/bin/vs run $p.vs 5000000 2>&1 | tail -1)
  echo "$pair $p run $r :: $out"
done; done; done
echo "load $(cut -d' ' -f1-3 /proc/loadavg)"
