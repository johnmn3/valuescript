#!/bin/bash
# r71-after.sh — after r71-build.sh lands: install, then the change's own tests (log /home/user/w/runs/after-r72.log):
# vsfdiag (identical? false = the flat map's cursor), flatsem + flatsem-forced vs the R6 baselines on three inputs,
# vanilla's store-hit phases (indicative under the lanes' load; the tables are r7-bars.sh on a quiet box).
L=/home/user/w/runs/after-r72.log; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
grep -q "R72-VERDICT: LANDED" /home/user/w/wt/r72/logs/driver.log || { say "DIE r7.2 not landed: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r72/logs/driver.log | tail -1)"; exit 1; }
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm; W=/home/user/w; V=$W/bench/v500k.txt; H=$B/specs/fold-fix/race-nk
cmp -s $B/src/vs/analyzer.vs /home/user/w/wt/tree/src/vs/analyzer.vs || { say "DIE branch analyzer differs from R7.2's source"; exit 1; }
mkdir -p $H/r7/pair72
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r72/pair/$f $K/ && cp -a /home/user/w/wt/r72/pair/$f $H/r7/pair72/ || { say "DIE install $f"; exit 1; }; done
say "installed R7.2: builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16)"
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
cd $H/r7
say "VSFDIAG: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag.vs --workers 1 -- $V 250000 2>&1 | grep DIAG | cut -c1-200)"
cd $H/r7/sem; ok=0; bad=0
for p in flatsem flatsem-forced; do for n in 5 50 3000; do
  timeout 900 $B/bin/vs mesh $PWD/$p.vs --workers 1 -- $PWD/sem$n.txt 250000 > r72-$p-$n.out 2>&1
  if cmp -s r72-$p-$n.out r6-$p-$n.out; then ok=$((ok+1)); else bad=$((bad+1)); say "FLATSEM DIFF $p $n: $(diff r6-$p-$n.out r72-$p-$n.out | head -8 | tr '\n' '|' | cut -c1-700)"; fi
done; done
say "FLATSEM: $ok of 6 outputs byte-equal to R6's, $bad differ"
cd $W/bin
for i in 1 2 3 4; do say "vanilla v500k 4w run $i: $(timeout 600 $B/bin/vs mesh vanilla_stream.vs --workers 4 -- $V 250000 phases 2>&1 | grep -E '^MAIN' | cut -c1-120) load1 $(cut -d' ' -f1 /proc/loadavg)"; done
say "hash $(timeout 600 $B/bin/vs mesh vanilla_stream.vs --workers 4 -- $V 250000 phases 2>&1 | grep -E '^\{|^stations=' | sha256sum | cut -c1-16) (cfast 9259dd6c5f124c92)"
say "AFTER-R7.2 DONE"
