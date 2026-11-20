#!/bin/bash
# r8-build.sh — RACE-NK pair R8 = R7.2 + lane U1 (the flat map a full core citizen: core.vs arms, program_runtime.vs
# arms ($fmp in $pitems $cnt mapq collq $eqv_m $wide_of), analyzer drops the force for kind flat), merged d3058b9ca.
# ORIGINAL HEADER (r7-build.sh): RACE-NK pair R7 = R6 + VSF, the flat map (change list frozen 2026-11-16, LOG.md "change list FROZEN"):
#   program_runtime.vs P1 rt-xxh3-128! · core.vs C0-C6 the FlatMap forms · analyzer.vs H1 H2 R1-R3 A1-A5 (r7/apply_vsf.py).
# Built in the clone /home/user/w/wt/tree over R6's records: one serial mint of analyzer.vs + core.vs (pair 13's builder
# b35b5bb0, the records' minter), the program_runtime port re-encoded (tools/reenc.sh: census k1, ref-emit, parity,
# kernel-records), its record directory swapped in, records check, the local commit, linkstream, byform-link,
# byform-land (SPEED-GATE). No kernel.wasm/runtime.wasm source change, so no kernel-rebuild.
# Expected ~31 min (receipts: R4 mint analyzer+core 7:42, R1 re-encode program_runtime 12:30, R4 link 6:00, land 4:04).
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r8; RN=/home/user/w/wt/renc
H=/home/user/valuescript/specs/fold-fix/race-nk; B=/home/user/valuescript
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R8-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R8 BUILD start; tree $(git -C $V log --oneline -1 | cut -c1-60)"
git -C $V log -1 --format=%s | grep -q '^R7.2:' || die "clone is not R7.2's"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "installed builder is not pair 13's (the records' minter)"
for f in analyzer.vs core.vs kernel/wasm/program_runtime.vs; do cp -a $B/src/vs/$f $V/src/vs/$f || die "copy $f"; done   # the merged branch's sources
for f in analyzer.vs core.vs kernel/wasm/program_runtime.vs; do cmp -s $V/src/vs/$f $B/src/vs/$f || die "clone $f differs from the branch's"; done
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
# the port first: the mint's own tree check reads every record, the program-runtime port's included (R7 run 1 died
# there, 12:06 AM ET: "RECORDS-STALE vs.kernel.wasm.program-runtime/module-form … re-encode the port")
RK="$(sha $K/program_runtime.vs)"
if [ -s $D/reenc.ok ] && [ "$(cat $D/reenc.ok)" = "$RK" ]; then say "reenc-pr: reused"; else
step reenc-pr 3600 bash $H/tools/reenc.sh program_runtime vs.kernel.wasm.program-runtime || { restore; die "reenc program_runtime: $(grep DIE $RN/reenc-program_runtime.log | tail -1)"; }
grep -q "REENC-DONE program_runtime" $RN/reenc-program_runtime.log || { restore; die "reenc program_runtime not done"; }
echo "$RK" > $D/reenc.ok; fi
rm -rf $D/records $D/mint-work; cp -a $V/records $D/records
rm -rf $D/records/vs.kernel.wasm.program-runtime
cp -a $RN/renc-program_runtime/vs.kernel.wasm.program-runtime $D/records/ || { restore; die "copy program-runtime"; }
step mint-an-core 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs src/vs/core.vs=src/vs/core.vs' _ "$T" "$D/mint-work" "$D/records" || { restore; grep -a '^E ' $D/mint-work/serial/*/ses.out 2>/dev/null | tail -5; die "mint analyzer+core"; }
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R8: U1 — the flat map a full citizen, over R7.2 (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R8 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R8-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
