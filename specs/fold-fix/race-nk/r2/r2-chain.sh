#!/bin/bash
# r2-chain.sh — R2's build (r2-build.sh), then its install in this branch's tree (the nine landed files + the analyzer
# applier at the source), each program's MESH RUN CACHE entry rewritten by one run, and the bar table through `vs`.
L=/home/user/w/runs/chain-r2.log
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
say "chain: r2-build.sh"
bash /home/user/valuescript/specs/fold-fix/race-nk/r2/r2-build.sh
grep -q "R2-VERDICT: LANDED" /home/user/w/wt/r2/logs/driver.log || { say "DIE r2-build: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r2/logs/driver.log | tail -2)"; exit 1; }
say "$(grep 'PAIR R2 LANDED' /home/user/w/wt/r2/logs/driver.log)"
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm
python3 $B/specs/fold-fix/race-nk/r2/apply_rowmmap_an.py $B >> $L 2>&1 || { say "DIE apply in branch"; exit 1; }
cmp $B/src/vs/analyzer.vs /home/user/w/wt/tree/src/vs/analyzer.vs || { say "DIE branch analyzer differs from R2's build source"; exit 1; }
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r2/pair/$f $K/ || { say "DIE install $f"; exit 1; }; done
say "installed R2 in the branch: builder $(sha256sum $K/valuescript.wasm | cut -c1-16)"
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
cd /home/user/w/bin
for p in vanilla_stream bench_stream; do
  a="250000 phases"; [ $p = bench_stream ] && a="4 8388608 phases"
  timeout 900 $B/bin/vs mesh $p.vs --workers 4 -- /home/user/w/bench/v500k.txt $a > /home/user/w/runs/warm-$p.out 2>&1 || { say "DIE warm $p: $(tail -2 /home/user/w/runs/warm-$p.out)"; exit 1; }
  say "warm $p: $(grep MAIN /home/user/w/runs/warm-$p.out | cut -c1-100)"
done
W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt
python3 $W/tools/bars.py 9 \
 "vs-van-v500k-1w|1|$V|vs:$B:vanilla_stream|250000 phases" "vs-van-v500k-4w|4|$V|vs:$B:vanilla_stream|250000 phases" \
 "vs-van-m5-1w|1|$M|vs:$B:vanilla_stream|250000 phases" "vs-van-m5-4w|4|$M|vs:$B:vanilla_stream|250000 phases" \
 "vs-bs-v500k-1w|1|$V|vs:$B:bench_stream|1 8388608 phases" "vs-bs-v500k-4w|4|$V|vs:$B:bench_stream|4 8388608 phases" \
 "vs-bs-m5-1w|1|$M|vs:$B:bench_stream|1 8388608 phases" "vs-bs-m5-4w|4|$M|vs:$B:bench_stream|4 8388608 phases" \
 "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" > $W/runs/r2-vs-bars.txt 2>&1
say "R2-BARS-DONE"
