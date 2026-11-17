#!/bin/bash
# r5-build.sh — RACE-NK pair R5 = R4 + THE FOLD STORE (analyzer.vs: the ROW helpers ask the host's fold store for the
# merged window first and put it after a fold — rd-tpl-20, rd-tpl-21, rd-tpl-22, rd-names-free?; claimed in LOG.md
# 2026-11-16 8:40 PM ET), built in the clone /home/user/w/wt/tree (vs -> .) over R4's records. One serial mint of
# analyzer.vs (pair 13's builder b35b5bb0, the records' minter), records check, the local commit, linkstream,
# byform-link, byform-land (its SPEED-GATE). Expected ~18 min (R4's receipts: mint 7:42, link 6:00, land 4:04).
# ONE log: logs/driver.log.
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r5
H=/home/user/valuescript/specs/fold-fix/race-nk/r5
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R5-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R5 BUILD start; tree $(git -C $V log --oneline -1 | cut -c1-60)"
grep -q "RACE-NK-R4 EAGERMAP" $V/src/vs/analyzer.vs && grep -q "RACE-NK-R4 NUMARITY" $V/src/vs/core.vs || die "clone is not R4's"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "installed builder is not pair 13's (the records' minter)"
grep -q '__row-cget' $V/src/vs/analyzer.vs || { python3 $H/apply_foldstore_an.py $V/src/vs/analyzer.vs || die apply_foldstore_an; }
cmp -s $V/src/vs/analyzer.vs /home/user/valuescript/src/vs/analyzer.vs || die "clone analyzer differs from the branch's"
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
MK="$(sha $V/src/vs/analyzer.vs)"
if [ -s $D/mint.ok ] && [ "$(cat $D/mint.ok)" = "$MK" ]; then say "mint-an: reused"; else
rm -rf $D/records $D/mint.ok; cp -a $V/records $D/records
step mint-an 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs' _ "$T" "$D/mint-work" "$D/records" || { restore; grep -a '^E ' $D/mint-work/serial/*/ses.out 2>/dev/null | tail -5; die "mint analyzer"; }
echo "$MK" > $D/mint.ok; fi
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R5: THE FOLD STORE over R4 (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R5 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R5-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
