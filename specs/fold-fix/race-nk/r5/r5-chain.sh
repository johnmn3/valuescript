#!/bin/bash
# r5-chain.sh — R5's build (r5-build.sh), its install in this branch's tree (the nine landed files; the branch's
# analyzer must equal the build's source), each program's MESH RUN CACHE entry rewritten by one run, then:
#   COLD table: the 12 bar rows with VS_MESH_FOLD=0 (no store: every run folds — Bars 1-3 measured as before)
#   REPEAT table: vanilla rows + cfast with the store on, each input put once first (Bar 4's repeats)
#   the store's own checks through the real vanilla_stream: an in-place edit with mtime restored misses and answers
#   the new file's cfast hash; the first run of a fresh copy (miss + put) timed.
L=/home/user/w/runs/chain-r5.log
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
say "chain: r5-build.sh"
[ "${SKIP_BUILD:-0}" = 1 ] || bash /home/user/valuescript/specs/fold-fix/race-nk/r5/r5-build.sh
grep -q "R5-VERDICT: LANDED" /home/user/w/wt/r5/logs/driver.log || { say "DIE r5-build: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r5/logs/driver.log | tail -2)"; exit 1; }
say "$(grep 'PAIR R5 LANDED' /home/user/w/wt/r5/logs/driver.log)"
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm
cmp $B/src/vs/analyzer.vs /home/user/w/wt/tree/src/vs/analyzer.vs || { say "DIE branch analyzer differs from R5's build source"; exit 1; }
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r5/pair/$f $K/ || { say "DIE install $f"; exit 1; }; done
say "installed R5 in the branch: builder $(sha256sum $K/valuescript.wasm | cut -c1-16)"
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt
cd $W/bin
for p in vanilla_stream bench_stream; do
  a="250000 phases"; [ $p = bench_stream ] && a="4 8388608 phases"
  VS_MESH_FOLD=0 timeout 900 $B/bin/vs mesh $p.vs --workers 4 -- $V $a > $W/runs/warm-$p.out 2>&1 || { say "DIE warm $p: $(tail -2 $W/runs/warm-$p.out)"; exit 1; }
  say "warm $p: $(grep MAIN $W/runs/warm-$p.out | cut -c1-100)"
done
grep -q '__row-cget' $B/src/vs/analyzer.vs || { say "DIE no fold store in the branch analyzer"; exit 1; }
ROWS=( "vs-van-v500k-1w|1|$V|vs:$B:vanilla_stream|250000 phases" "vs-van-v500k-4w|4|$V|vs:$B:vanilla_stream|250000 phases"
       "vs-van-m5-1w|1|$M|vs:$B:vanilla_stream|250000 phases" "vs-van-m5-4w|4|$M|vs:$B:vanilla_stream|250000 phases" )
CF=( "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" )
VS_MESH_FOLD=0 python3 $W/tools/bars.py 9 "${ROWS[@]}" \
 "vs-bs-v500k-1w|1|$V|vs:$B:bench_stream|1 8388608 phases" "vs-bs-v500k-4w|4|$V|vs:$B:bench_stream|4 8388608 phases" \
 "vs-bs-m5-1w|1|$M|vs:$B:bench_stream|1 8388608 phases" "vs-bs-m5-4w|4|$M|vs:$B:bench_stream|4 8388608 phases" \
 "${CF[@]}" > $W/runs/r5-cold-bars.txt 2>&1
say "R5-COLD-BARS-DONE"
for d in $V $M; do $B/bin/vs mesh vanilla_stream.vs --workers 4 -- $d 250000 phases > /dev/null 2>&1; done   # the puts
python3 $W/tools/bars.py 9 "${ROWS[@]}" "${CF[@]}" > $W/runs/r5-repeat-bars.txt 2>&1
say "R5-REPEAT-BARS-DONE"
# the store through the real program: a fresh copy (first run = miss + put, timed), its repeat, an in-place edit
F=$W/runs/r5-inv.txt; cp $M $F
h(){ grep -E '^\{|^stations=' | sha256sum | cut -c1-16; }
o=$($B/bin/vs mesh vanilla_stream.vs --workers 4 -- $F 250000 phases 2>&1); say "fresh copy first run: $(echo "$o" | h) $(echo "$o" | grep -o 'fold-ms [0-9]*') cfast $($W/bench/cfast $F --workers 1 2>/dev/null | h)"
o=$($B/bin/vs mesh vanilla_stream.vs --workers 4 -- $F 250000 phases 2>&1); say "fresh copy repeat: $(echo "$o" | h) $(echo "$o" | grep -o 'fold-ms [0-9]*')"
python3 - $F <<'PY'
import sys, os
p = sys.argv[1]; st = os.stat(p)
with open(p, 'r+b') as f:
    d = f.read(200); i = d.index(b';') + 1; j = i + (1 if d[i:i+1] == b'-' else 0)
    c = d[j:j+1]; f.seek(j); f.write(b'9' if c != b'9' else b'8')
os.utime(p, ns=(st.st_atime_ns, st.st_mtime_ns))
PY
o=$($B/bin/vs mesh vanilla_stream.vs --workers 4 -- $F 250000 phases 2>&1); say "in-place edit, mtime restored: $(echo "$o" | h) $(echo "$o" | grep -o 'fold-ms [0-9]*') cfast $($W/bench/cfast $F --workers 1 2>/dev/null | h)"
rm -f $F
say "R5-CHECKS-DONE"
