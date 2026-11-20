#!/bin/bash
# r7-after.sh — after r7-build.sh lands: install the nine files in this branch, then the tests the change names (one log
# /home/user/w/runs/after-r7.log): (1) flatsem and flatsem-forced on the 5 / 50 / 3,000-station inputs, each output
# byte-equal to its R6 baseline (r7/sem/r6-*.out); (2) vanilla under VS_ROW_TRACE=1 — the analyzer's own account of
# which forms read stats by cursor and which force it; (3) the REPEAT table, then the COLD table (VS_MESH_FOLD=0):
# vanilla and cfast at v500k / m5, 1 and 4 workers, best of 9 interleaved (tools/bars.py).
L=/home/user/w/runs/after-r7.log; mkdir -p /home/user/w/runs; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
grep -q "R7-VERDICT: LANDED" /home/user/w/wt/r7/logs/driver.log || { say "DIE r7 not landed: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r7/logs/driver.log | tail -1)"; exit 1; }
say "$(grep 'PAIR R7 LANDED' /home/user/w/wt/r7/logs/driver.log)"
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm; W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt; H=$B/specs/fold-fix/race-nk
for f in analyzer.vs core.vs kernel/wasm/program_runtime.vs; do cmp -s $B/src/vs/$f /home/user/w/wt/tree/src/vs/$f || { say "DIE branch $f differs from R7's source"; exit 1; }; done
mkdir -p $H/r7/pair
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r7/pair/$f $K/ && cp -a /home/user/w/wt/r7/pair/$f $H/r7/pair/ || { say "DIE install $f"; exit 1; }; done
say "installed R7: builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16)"
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
cd $H/r7/sem
ok=0; bad=0
for p in flatsem flatsem-forced; do for n in 5 50 3000; do
  timeout 900 $B/bin/vs mesh $PWD/$p.vs --workers 1 -- $PWD/sem$n.txt 250000 > r7-$p-$n.out 2>&1
  if cmp -s r7-$p-$n.out r6-$p-$n.out; then ok=$((ok+1)); else bad=$((bad+1)); say "FLATSEM DIFF $p $n: $(diff r6-$p-$n.out r7-$p-$n.out | head -6 | tr '\n' '|' | cut -c1-600)"; fi
done; done
say "FLATSEM: $ok of 6 outputs byte-equal to R6's, $bad differ"
cd $W/bin
VS_ROW_TRACE=1 VS_MESH_FOLD=0 timeout 900 $B/bin/vs mesh vanilla_stream.vs --workers 4 -- $V 250000 phases > $W/runs/r7-trace.out 2>&1
say "TRACE (VSF / force lines): $(grep -E 'VSF|force' $W/runs/r7-trace.out | sort | uniq -c | tr '\n' '|' | cut -c1-900)"
say "vanilla cold v500k 4w: $(grep MAIN $W/runs/r7-trace.out | cut -c1-120) hash $(grep -E '^\{|^stations=' $W/runs/r7-trace.out | sha256sum | cut -c1-16) (cfast 9259dd6c5f124c92 by bars.py's own hash rule)"
# the tables need a quiet box: BARS=0 skips them (the lanes share these four cores); r7-bars.sh runs them alone
[ "${BARS:-1}" = 0 ] && { say "AFTER-R7 (correctness) DONE; tables deferred to r7-bars.sh"; exit 0; }
ROWS=( "vs-van-v500k-1w|1|$V|vs:$B:vanilla_stream|250000 phases" "vs-van-v500k-4w|4|$V|vs:$B:vanilla_stream|250000 phases"
       "vs-van-m5-1w|1|$M|vs:$B:vanilla_stream|250000 phases" "vs-van-m5-4w|4|$M|vs:$B:vanilla_stream|250000 phases" )
CF=( "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" )
say "REPEAT table start, load1 $(cut -d' ' -f1 /proc/loadavg)"
python3 $H/tools/bars.py 9 "${ROWS[@]}" "${CF[@]}" > $H/results/r7-repeat-bars.txt 2>&1
say "COLD table start, load1 $(cut -d' ' -f1 /proc/loadavg)"
VS_MESH_FOLD=0 python3 $H/tools/bars.py 9 "${ROWS[@]}" "${CF[@]}" > $H/results/r7-cold-bars.txt 2>&1
say "AFTER-R7 DONE"
