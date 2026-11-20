#!/bin/bash
# p17-ab.sh — pair 17's "hash at the delimiter" (the other lane's edit_pair17.py, rd-tpl-9 + rd-tpl-10) measured BEFORE a
# build: the ROW helpers as the analyzer emits them (flat/u4b/gen_u4bprobe.py vec), from R9D's analyzer (p17-base.vs)
# and from it with the edit applied (p17-edit.vs), as program defns on the installed R9D pair; interleaved, cold
# (VS_MESH_FOLD=0), 1 worker; each line: the answer's hash (= cfast's) and the probe's own fold-ms.
H=$(cd "$(dirname "$0")" && pwd); B=/home/user/valuescript; O=$H/ab; mkdir -p $O
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH VS_MESH_FOLD=0
for v in base edit; do timeout 900 $B/bin/vs mesh $H/p17-$v.vs --workers 1 -- /home/user/w/bench/v500k.txt lean > $O/warm-$v.out 2>&1; echo "compiled $v rc=$?"; done
for r in 1 2 3 4 5 6 7; do for inp in m5 v500k; do for v in base edit; do
  out=$(timeout 300 $B/bin/vs mesh $H/p17-$v.vs --workers 1 -- /home/user/w/bench/$inp.txt lean 2>&1)
  h=$(printf '%s\n' "$out" | grep -a -e '^{' -e '^stations=' | sha256sum | cut -c1-16)
  echo "r$r $inp $v hash $h $(printf '%s\n' "$out" | grep -ao 'fold-ms [0-9]*' | head -1) $(printf '%s\n' "$out" | grep -ao 'wall-ms [0-9]*\|total-ms [0-9]*' | head -1)"
done; done; done
