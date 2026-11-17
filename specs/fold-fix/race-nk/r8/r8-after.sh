#!/bin/bash
# r8-after.sh — after r8-build.sh lands: install the pair, then the tests the change names (log /home/user/w/runs/after-r8.log):
# U1's u1-after.sh (its own log: flat/u1/after/after.log), r7/vsfdiag.vs and its forced twin (identical-rows false / true),
# r7/sem flatsem + flatsem-forced vs the R6 baselines.
L=/home/user/w/runs/after-r8.log; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
grep -q "R8-VERDICT: LANDED" /home/user/w/wt/r8/logs/driver.log || { say "DIE r8 not landed: $(grep -E 'DIE|VERDICT' /home/user/w/wt/r8/logs/driver.log | tail -1)"; exit 1; }
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm; W=/home/user/w; V=$W/bench/v500k.txt; H=$B/specs/fold-fix/race-nk
for f in analyzer.vs core.vs kernel/wasm/program_runtime.vs; do cmp -s $B/src/vs/$f /home/user/w/wt/tree/src/vs/$f || { say "DIE branch $f differs from R8's source"; exit 1; }; done
mkdir -p $H/r8/pair
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do cp -a /home/user/w/wt/r8/pair/$f $K/ && cp -a /home/user/w/wt/r8/pair/$f $H/r8/pair/ || { say "DIE install $f"; exit 1; }; done
say "installed R8: builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16)"
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
cd $H/r7
say "VSFDIAG: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-60) (want false)"
say "VSFDIAG-FORCED: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag-forced.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-60) (want true)"
cd $H/r7/sem; ok=0; bad=0
for p in flatsem flatsem-forced; do for n in 5 50 3000; do
  timeout 900 $B/bin/vs mesh $PWD/$p.vs --workers 1 -- $PWD/sem$n.txt 250000 > r8-$p-$n.out 2>&1
  if cmp -s r8-$p-$n.out r6-$p-$n.out; then ok=$((ok+1)); else bad=$((bad+1)); say "FLATSEM DIFF $p $n: $(diff r6-$p-$n.out r8-$p-$n.out | head -8 | tr '\n' '|' | cut -c1-700)"; fi
done; done
say "FLATSEM: $ok of 6 outputs byte-equal to R6's, $bad differ"
say "U1-AFTER start (its log: $H/flat/u1/after/after.log)"
bash $H/flat/u1/u1-after.sh $B
say "U1-AFTER: $(grep -cE 'TEST .*VS-TEST' $H/flat/u1/after/after.log) test lines; $(grep -E 'PROBE|TWINS' $H/flat/u1/after/after.log | tr '\n' '|' | cut -c1-900)"
say "AFTER-R8 DONE"
