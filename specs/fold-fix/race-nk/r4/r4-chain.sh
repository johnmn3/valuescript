#!/bin/bash
# r4-chain.sh — R4's build (r4-build.sh), then its install in this branch's tree (the nine landed files; the branch's
# analyzer + core must equal the build's sources), each program's MESH RUN CACHE entry rewritten by one run, and the bar table through `vs`.
L=/home/user/w/runs/chain-r4.log
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
say "chain: r4-build.sh"
[ "${SKIP_BUILD:-0}" = 1 ] || bash /home/user/valuescript/specs/fold-fix/race-nk/r4/r4-build.sh
grep -q "R4-VERDICT: LANDED" /home/user/w/wt/r4/logs/driver.log || { say "DIE r4-build: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r4/logs/driver.log | tail -2)"; exit 1; }
say "$(grep 'PAIR R4 LANDED' /home/user/w/wt/r4/logs/driver.log)"
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm
python3 $B/specs/fold-fix/race-nk/r4/apply_eagermap_an.py $B >> $L 2>&1 && python3 $B/specs/fold-fix/race-nk/r4/apply_numarity_core.py $B >> $L 2>&1 || { say "DIE apply in branch"; exit 1; }
for f in analyzer.vs core.vs; do cmp $B/src/vs/$f /home/user/w/wt/tree/src/vs/$f || { say "DIE branch $f differs from R4's build source"; exit 1; }; done
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r4/pair/$f $K/ || { say "DIE install $f"; exit 1; }; done
say "installed R4 in the branch: builder $(sha256sum $K/valuescript.wasm | cut -c1-16)"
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
 "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" > $W/runs/r4-vs-bars.txt 2>&1
say "R4-BARS-DONE"
# the units' own checks: the format (vanilla v500k 1w, 9 runs, format-ms) and the 5-operand + (plusp)
for t in plusp van4; do src=/home/user/w/probe5/plusp.vs; [ $t = van4 ] && src=/home/user/w/bin/vanilla_stream.vs
  bash /home/user/w/tools/build.sh $B $t $src >> $L 2>&1 || { say "DIE build $t"; exit 1; }; done
say "plusp: $(/home/user/valuescript/term/hosts/c/vs-embed mesh $W/bin/plusp.threads.wasm --workers 1 2>/dev/null | grep '^P' | awk '{print $2, $6}' | tr '\n' ';')"
say "van4 v500k 1w format-ms: $(for i in 1 2 3 4 5 6 7 8 9; do /home/user/valuescript/term/hosts/c/vs-embed mesh $W/bin/van4.threads.wasm --workers 1 -- $V 250000 phases 2>/dev/null | grep -o 'format-ms [0-9]*' | cut -d' ' -f2; done | tr '\n' ' ')"
say "van4 hash: $(/home/user/valuescript/term/hosts/c/vs-embed mesh $W/bin/van4.threads.wasm --workers 1 -- $V 250000 phases 2>/dev/null | grep -v '^MAIN' | sha256sum | cut -c1-16)"
say "R4-CHECKS-DONE"
