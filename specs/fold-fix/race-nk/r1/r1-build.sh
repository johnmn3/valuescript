#!/bin/bash
# r1-build.sh — RACE-NK pair R1 = pair 13 + ROWK1 + ROWMAP, built in the clone /home/user/w/wt/tree (vs -> .).
# Inputs made before it runs (each with its own log): the universe mint of the 13 corpus files with the in-tree pair-13
# builder b35b5bb0 (/home/user/w/wt/mint/root), the re-encoded kernel-port records of boot.vs and of program_runtime.vs
# WITH apply_rowmap_rt.py applied (/home/user/w/wt/renc/renc-{boot,program_runtime}). Steps: the analyzer + core
# appliers; core_vars at its repro-pair6 pin for the mint and the check (pair13-linux.sh's rule); the two edited files
# re-minted serially into a copy of the mint root; the records tree assembled (corpus mint + the two re-encoded ports +
# the tree's closures/slab-io/vars); records check stale 0 · doubled 0; the source commit (local); linkstream;
# byform-link (KERNEL_KEYSTREAM=1); byform-land (its SPEED-GATE against the committed pair 13). ONE log: logs/driver.log.
# Every toolchain script is run as vs/toolchain/<x> from the clone root: the scripts find the repo two directories above
# their own path, and the clone has vs -> . (run as toolchain/<x>, mint-records looked for /home/user/w/wt/vs/...).
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r1; MW=/home/user/w/wt/mint; RN=/home/user/w/wt/renc
H=/home/user/valuescript/specs/fold-fix/race-nk/r1
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R1-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R1 BUILD start; tree $(git -C $V log --oneline -1 | cut -c1-60)"
# 0. preconditions
[ -d $MW/root/vs.core ] || die "universe mint root missing"
[ -d $RN/renc-boot/vs.kernel.wasm.boot ] || die "boot re-encode missing"
[ -d $RN/renc-program_runtime/vs.kernel.wasm.program-runtime ] || die "program_runtime re-encode missing"
grep -q "RACE-NK-ROWMAP" $K/program_runtime.vs || die "program_runtime.vs lacks the ROWMAP row (re-encode input)"
grep -rqa "rt-row-map" $RN/renc-program_runtime/vs.kernel.wasm.program-runtime || die "re-encoded records carry no rt-row-map"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "installed builder is not pair 13's"
[ "$(sha $K/kernel.wasm | cut -c1-8)" = 533eb891 ] || die "installed kernel is not pair 13's"
# 1. the analyzer and core halves at the source
python3 $H/apply_row_an.py $V || die apply_row_an
python3 $H/apply_rowmap_core.py $V || die apply_rowmap_core
grep -q "RACE-NK-R1" $V/src/vs/analyzer.vs && grep -q "RACE-NK-ROWMAP" $V/src/vs/core.vs || die "splices absent"
# 2. core_vars at its repro-pair6 pin during the mint and the check
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
# 3. the two edited corpus files re-minted into a copy of the universe root
MK="$(sha $V/src/vs/analyzer.vs) $(sha $V/src/vs/core.vs) $(sha $MW/root/vs.core/../../mint.log 2>/dev/null)"
if [ -s $D/mint.ok ] && [ "$(cat $D/mint.ok)" = "$MK" ]; then say "mint-an-core: reused (the same two sources were minted into $D/root)"; else
rm -rf $D/root $D/mint.ok; cp -a $MW/root $D/root
step mint-an-core 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/core.vs=src/vs/core.vs src/vs/analyzer.vs=src/vs/analyzer.vs' _ "$T" "$D/mint-work" "$D/root" || { restore; grep -a '^E ' $D/mint-work/serial/*/ses.out 2>/dev/null | tail -5; die "mint analyzer+core"; }
echo "$MK" > $D/mint.ok; fi
# 4. the records tree: corpus (mint) + kernel ports (boot, program-runtime re-encoded; closures, slab-io, vars the tree's)
rm -rf $D/records; cp -a $D/root $D/records
# vars: re-encoded with core_vars at the same repro-pair6 pin (its context carries the core-name roster read from
# core_vars.vs; the tree's vars records predate both versions — try 2's check: vars/module-form STALE)
for ns in vs.kernel.wasm.closures vs.kernel.wasm.slab-io; do cp -a $V/records/$ns $D/records/ || die "copy $ns"; done
[ -d $RN/renc-vars/vs.kernel.wasm.vars ] || die "vars re-encode missing"
cp -a $RN/renc-vars/vs.kernel.wasm.vars $D/records/ || die "copy vars"
cp -a $RN/renc-boot/vs.kernel.wasm.boot $D/records/ || die "copy boot"
cp -a $RN/renc-program_runtime/vs.kernel.wasm.program-runtime $D/records/ || die "copy program-runtime"
say "records namespaces: $(ls $D/records | tr '\n' ' ')"
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
# 5. the source commit (local to the clone)
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R1: ROWK1 + ROWMAP over pair-13 records (local)"; C=$(git rev-parse HEAD); say "source commit $C"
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
say "PAIR R1 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R1-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
