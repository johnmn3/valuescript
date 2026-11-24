#!/usr/bin/env bash
# the generic path's time breakdown under the installed pair (VS_F6=0): van_split (split forced before the timer) and
# scale2 (the parallel chunk folds alone, the fold + merge, the merge alone), at 1 and 4 workers, load beside
cd /home/user/valuescript/.claude/worktrees/agent-a15a01cfbbbc6e9ef && export VS_MESH_PREOPEN="$PWD" VS_F6=0
echo "== pair $(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)"
for w in 1 4; do
  echo "w $w load $(cut -d' ' -f1 /proc/loadavg) van_split :: $(bin/vs mesh specs/fold-fix/probes/c11/van_split.vs --workers $w -- .work/a/v500k.txt 20000 phases 2>&1 | grep MAIN)"
  echo "w $w load $(cut -d' ' -f1 /proc/loadavg) scale2 :: $(bin/vs mesh specs/fold-fix/probes/c11/scale2.vs --workers $w -- .work/a/v500k.txt 20000 2>&1 | grep -E 'ms' | tr '\n' ' ')"
done
