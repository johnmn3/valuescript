#!/usr/bin/env bash
# sb1.sh — MASTER-PLAN §2 SB1 on the landed pair: whole-process wall at 1 and 4 workers, vs-mesh, 500k, chunk-lines
# 250000 with phases (the u0 recipe's shape), old (G0, pair 756da5f9) vs new interleaved ×3, each on a quiet box.
set -u
S=/tmp/claude-0/-home-user/0194aa4f-6eb4-5759-8933-3c73db4afd78/scratchpad; L=$S/landing; G=$L/speed/gates; G0=$L/speed/g0
V=/home/user/wt/integ/vs; D=$L/bench/data; MESH=$V/term/hosts/wasmtime/vs-mesh; export TMPDIR=$L/tmp
ts(){ TZ=America/New_York date '+%H:%M:%S ET'; }
hash(){ grep -E '^[{]|^stations=' $1 | sha256sum | cut -c1-16; }
others(){ pgrep -af '[v]s-mesh|[w]asmtime run|[b]yform|[m]int-records|[v]s test' | grep -v "$$" | cut -c1-60 | tr '\n' ';'; }
idle(){ local w=0; while [ -n "$(others)" ] && [ $w -lt 900 ]; do sleep 5; w=$((w+5)); done; echo -n "waited=${w}s load=$(cut -d' ' -f1 /proc/loadavg) "; }
for w in 1 4; do for i in 1 2 3; do for who in old new; do
  t=$G/vanilla.threads.wasm; [ $who = old ] && t=$G0/vanilla.threads.wasm
  idle; a=$EPOCHREALTIME
  ( cd $G && env -i PATH=$PATH HOME=$HOME TMPDIR=$TMPDIR timeout 600 python3 $MESH $t --workers $w -- $D/v500k.txt 250000 phases ) > $G/sb1-$who-$w-$i.out 2>/dev/null
  echo "SB1 ${w}w $who #$i wall=$(awk -v a=$a -v b=$EPOCHREALTIME 'BEGIN{printf "%.3f", b-a}')s $(hash $G/sb1-$who-$w-$i.out) $(grep -m1 MAIN $G/sb1-$who-$w-$i.out | cut -c1-100) ($(ts))"
done; done; done
