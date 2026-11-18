#!/bin/bash
# r11-after.sh — after r11-build.sh lands: install the pair (+ kernel.wasm, runtime.wasm), read .unresolved-callees, then
# the tests this landing names, one heavy process at a time. One log: /home/user/w/runs/after-r11.log (each test's own
# output beside it in /home/user/w/runs/r11/). FROZEN before the land (rule 22):
#  (0) the OWED check from R10: the tree's MERGED launcher with the R11 pair installed compiles the manifest tool, and the
#      tool's `members` reads vs/src/vs/reader.vs (R9D's pair + the merged launcher tripped at vs.file/read-file);
#  (1) R9's fixed reds: fin_u15_hash_test, assoc_odd_args_test; probes hs nil2 nil4;
#  (2) R8's VSFDIAG twins (false / true);
#  (3) U1's after-set; (4) U4b's after-set (vanilla_record + vanilla_stream hashes = cfast, the record within 10 %);
#  (5) eve on VS at this pin: a `:redef` dev image of R11's records (u5-dev.sh's two commands, R10's K1 kernel in its link
#      root) and eve's flat-io conformance test through THE SESSION (u5-conf.sh; dev-m3 answered 264 / 0).
L=/home/user/w/runs/after-r11.log; O=/home/user/w/runs/r11; mkdir -p $O; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
R=/home/user/w/wt/r11; grep -q "R11-VERDICT: LANDED" $R/logs/driver.log || { say "DIE r11 not landed"; exit 1; }
B=/home/user/valuescript; K=$B/src/vs/kernel/wasm; W=/home/user/w; V=$W/bench/v500k.txt; H=$B/specs/fold-fix/race-nk
P=$R/pair; WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
for f in analyzer.vs core.vs wasm/backend.vs kernel/wasm/program_runtime.vs kernel/wasm/boot.vs kernel/wasm/closures.vs kernel/wasm/eve.vs; do cmp -s $B/src/vs/$f /home/user/w/wt/tree/src/vs/$f || { say "DIE branch $f differs from R11's source"; exit 1; }; done
mkdir -p $H/r11/pair
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules kernel.wasm runtime.wasm; do cp -a $P/$f $K/$f && cp -a $P/$f $H/r11/pair/$f || { say "DIE install $f"; exit 1; }; done
say "installed R11: builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16) kernel $(sha256sum $K/kernel.wasm | cut -c1-16) runtime $(sha256sum $K/runtime.wasm | cut -c1-16)"
cd $B; bash scripts/check-unresolved-callees > $O/unres.log 2>&1
say "UNRES: $(grep -a 'UNRESOLVED-CALLEES:' $O/unres.log | tail -1) · STALE lines $(grep -ac STALE $O/unres.log)"
# ── (0) the owed manifest-tool check (the shipped combination: this tree's launcher, the installed R11 pair) ──
c=$(cd $B && bash scripts/vs-wasm-leg --tool manifest 2> $O/manifest-tool.log | tail -1)
if [ -s "$c" ]; then rm -f $O/reader.members; "${WT[@]}" --dir /::/ $c members $B/src/vs/reader.vs $O/reader.members > $O/manifest-members.out 2>&1
  say "MANIFEST-TOOL: $(sha256sum < $c | cut -c1-16) · members rc=$? · $(head -c 160 $O/manifest-members.out | tr '\n' '|') · file $(stat -c %s $O/reader.members 2>/dev/null || echo none) B"
else say "MANIFEST-TOOL: compile failed ($(tail -2 $O/manifest-tool.log | tr '\n' '|' | cut -c1-300))"; fi
# ── (1) R9's fixed reds ──
for f in fin_u15_hash_test assoc_odd_args_test; do timeout 600 bin/vs test test/vs/$f.vs > $O/test-$f.out 2>&1; say "TEST $f: $(grep -a 'VS-TEST' $O/test-$f.out | tail -1)"; done
cd $H/r8/pre; for p in hs nil2 nil4; do timeout 600 $B/bin/vs mesh $PWD/$p.vs --workers 1 > $O/$p.out 2>&1; say "PROBE $p: $(tr '\n' '|' < $O/$p.out | cut -c1-400)"; done
# ── (2) R8's VSFDIAG twins ──
cd $H/r7
say "VSFDIAG: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-60) (want false)"
say "VSFDIAG-FORCED: $(timeout 900 $B/bin/vs mesh $PWD/vsfdiag-forced.vs --workers 1 -- $V 250000 2>&1 | grep -a DIAG | cut -c1-60) (want true)"
# ── (3) U1's after-set ──
say "U1-AFTER start"; bash $H/flat/u1/u1-after.sh $B
say "U1-AFTER: $(grep -E 'PROBE|TWINS|TEST' $H/flat/u1/after/after.log | tr '\n' '|' | cut -c1-1400)"
# ── (4) U4b's after-set ──
say "U4B-AFTER start"; bash $H/flat/u4b/u4b-after.sh $B
say "U4B-AFTER done ($(wc -l < $H/flat/u4b/after/after.log) lines): $(grep -aiE 'hash|wall|ratio|SITE' $H/flat/u4b/after/after.log | tail -8 | tr '\n' '|' | cut -c1-900)"
# ── (5) eve on VS at this pin ──
M=/home/user/w/wt/r11mint; X=$O/dev; rm -rf $X; mkdir -p $X/tmp
cp -a $R/../r10/kernel.wasm $M/src/vs/kernel/wasm/kernel.wasm || { say "DIE dev root kernel"; exit 1; }
rm -rf $M/records; cp -a $B/records $M/records
(cd $M && TMPDIR=$X/tmp timeout 600 python3 vs/toolchain/records.py linkstream vs/records $X/stream) > $X/link.log 2>&1 &&
(cd $M && TMPDIR=$X/tmp BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 timeout 1500 vs/toolchain/byform-link $X/work $X/stream) >> $X/link.log 2>&1
say "DEV IMAGE: rc=$? $(grep -a 'byform VALID\|ARM-CHECK\|UNRESOLVED-CALLEES' $X/link.log | tr '\n' '|' | cut -c1-400) sha $(sha256sum < $X/work/byform.wasm 2>/dev/null | cut -c1-16)"
if [ -s $X/work/byform.wasm ]; then
  sed -e 's#^U5=/home/user/w/wt/u5; X=/home/user/w/runs/u5/$LBL; C=/home/user/w/runs/u5/cache-#U5=/home/user/valuescript; X=/home/user/w/runs/r11/$LBL; C=/home/user/w/runs/r11/cache-#' $H/u5/u5-conf.sh > $O/conf.sh
  bash $O/conf.sh conf $X/work/byform.wasm test/eve/runner/vs_flat_io_main.vs /home/user/w/eve-u5
  say "CONFORMANCE: $(tr '\n' '|' < $O/conf/summary | cut -c1-900)"
fi
say "AFTER-R11 DONE"
