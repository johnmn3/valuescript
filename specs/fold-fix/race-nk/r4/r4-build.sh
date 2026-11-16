#!/bin/bash
# r4-build.sh — RACE-NK pair R4 = R3 + EAGERMAP (analyzer: a whole-realizing consumer's lazy map reads as mapv) +
# NUMARITY (core.vs: the fold names' exact 5- to 8-operand rows), built in the clone /home/user/w/wt/tree (vs -> .) over
# R3's records. Precheck (r4-precheck.log): stale 1 — vs.analyzer/rd-rewrite — doubled 0, no kernel-port stale: one
# serial mint of analyzer.vs + core.vs, no re-encode. Then records check, the local commit, linkstream, byform-link,
# byform-land (its SPEED-GATE). ONE log: logs/driver.log.
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r4; MW=/home/user/w/wt/mint; RN=/home/user/w/wt/renc
H=/home/user/valuescript/specs/fold-fix/race-nk/r4
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R4-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R4 BUILD start; tree $(git -C $V log --oneline -1 | cut -c1-60)"
# 0. preconditions: the clone carries R3 (its records installed by r3-build.sh, its sources committed locally)
grep -q "RACE-NK-R3" $V/src/vs/analyzer.vs && grep -q "PAIR14-SEQFIX" $V/src/vs/core.vs || die "clone is not R3's"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "installed builder is not pair 13's (the records' minter)"
# 1. the two edits at the source (each applier is idempotent)
python3 $H/apply_eagermap_an.py $V || die apply_eagermap_an
python3 $H/apply_numarity_core.py $V || die apply_numarity_core
grep -q "RACE-NK-R4 EAGERMAP" $V/src/vs/analyzer.vs && grep -q "RACE-NK-R4 NUMARITY" $V/src/vs/core.vs || die "R4 edits absent"
# 2. core_vars at its repro-pair6 pin during the mint and the check
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
# 3. analyzer.vs and core.vs re-minted serially into a copy of the clone's records (R3's tree)
MK="$(sha $V/src/vs/analyzer.vs) $(sha $V/src/vs/core.vs)"
if [ -s $D/mint.ok ] && [ "$(cat $D/mint.ok)" = "$MK" ]; then say "mint-an-core: reused"; else
rm -rf $D/records $D/mint.ok; cp -a $V/records $D/records
step mint-an-core 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs src/vs/core.vs=src/vs/core.vs' _ "$T" "$D/mint-work" "$D/records" || { restore; grep -a '^E ' $D/mint-work/serial/*/ses.out 2>/dev/null | tail -5; die "mint analyzer+core"; }
echo "$MK" > $D/mint.ok; fi
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
# 5. the source commit (local to the clone)
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R4: EAGERMAP + NUMARITY over R3 (local)"; C=$(git rev-parse HEAD); say "source commit $C"
# 6. link and land
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R4 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R4-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
