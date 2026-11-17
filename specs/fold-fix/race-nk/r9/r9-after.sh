#!/bin/bash
# r9-after.sh — after r9-build.sh lands: install the pair (+ kernel.wasm, runtime.wasm), settle .unresolved-callees (only
# U3's four named STALE lines may go), then the tests r9/CHANGES.md names, one heavy process at a time. One log:
# /home/user/w/runs/after-r9.log (each test's own output beside it in /home/user/w/runs/r9/).
L=/home/user/w/runs/after-r9.log; O=/home/user/w/runs/r9; mkdir -p $O; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
grep -q "R9-VERDICT: LANDED" /home/user/w/wt/r9/logs/driver.log || { say "DIE r9 not landed"; exit 1; }
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm; W=/home/user/w; V=$W/bench/v500k.txt; H=$B/specs/fold-fix/race-nk
P=/home/user/w/wt/r9/pair
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
for f in analyzer.vs core.vs kernel/wasm/program_runtime.vs kernel/wasm/eve.vs; do cmp -s $B/src/vs/$f /home/user/w/wt/tree/src/vs/$f || { say "DIE branch $f differs from R9's source"; exit 1; }; done
mkdir -p $H/r9/pair
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules kernel.wasm runtime.wasm; do cp -a $P/$f $K/$f && cp -a $P/$f $H/r9/pair/$f || { say "DIE install $f"; exit 1; }; done
say "installed R9: builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16) kernel $(sha256sum $K/kernel.wasm | cut -c1-16) runtime $(sha256sum $K/runtime.wasm | cut -c1-16)"
# ── settle the declared list: U3's four lines only ──
cd $B; bash scripts/check-unresolved-callees > $O/unres-1.log 2>&1
say "UNRES before: $(grep -a 'UNRESOLVED-CALLEES:' $O/unres-1.log | tail -1)"
for n in vs.core/am-seq-arm vs.core/js-array-seq-arm vs.core/seq-chain js/Array.from; do
  if grep -aq "STALE.*$n\|$n.*STALE" $O/unres-1.log; then python3 - "$n" <<'PY'
import sys,re
n=sys.argv[1]; p='.unresolved-callees'; ls=open(p).read().split('\n')
out=[l for l in ls if not re.match(r'^'+re.escape(n)+r'\s', l)]
assert len(out)==len(ls)-1, n
open(p,'w').write('\n'.join(out))
PY
  say "UNRES: removed STALE $n"; fi
done
bash scripts/check-unresolved-callees > $O/unres-2.log 2>&1
say "UNRES after: $(grep -a 'UNRESOLVED-CALLEES:' $O/unres-2.log | tail -1)"
# ── (1)(2) the two reds R8's tests found, now fixed ──
for f in fin_u15_hash_test assoc_odd_args_test; do timeout 600 bin/vs test test/vs/$f.vs > $O/test-$f.out 2>&1; say "TEST $f: $(grep -a 'VS-TEST' $O/test-$f.out | tail -1)"; done
cd $H/r8/pre; for p in hs nil2 nil4; do timeout 600 $B/bin/vs mesh $PWD/$p.vs --workers 1 > $O/$p.out 2>&1; say "PROBE $p: $(tr '\n' '|' < $O/$p.out | cut -c1-400)"; done
# ── (3) R8's own set: the vsfdiag twins ──
cd $H/r7
say "VSFDIAG: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-60) (want false)"
say "VSFDIAG-FORCED: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag-forced.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-60) (want true)"
# ── (4) U1's after-set (its log: flat/u1/after/after.log) ──
say "U1-AFTER start"; bash $H/flat/u1/u1-after.sh $B
say "U1-AFTER: $(grep -E 'PROBE|TWINS|TEST' $H/flat/u1/after/after.log | tr '\n' '|' | cut -c1-1400)"
# ── (5) U4b's after-set (its log: flat/u4b/after/after.log) ──
say "U4B-AFTER start"; bash $H/flat/u4b/u4b-after.sh $B
say "U4B-AFTER done ($(wc -l < $H/flat/u4b/after/after.log) lines; read the log)"
say "AFTER-R9 DONE (U3's end-to-end: r9/r9-dev.sh — a redef dev image of R9's records + flat1.vs in THE SESSION)"
