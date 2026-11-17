#!/bin/bash
# r6-build.sh — RACE-NK pair R6 = R5 + two kernel-port changes (change list frozen 2026-11-16 8:48 PM ET, LOG.md):
#   ENVBIG   boot.vs enc-policy!: an environment past the staging block's areas is read into a block of its own size
#            (it was skipped whole: VS_SLAB_ENCRYPT and THE SWITCHES silently ignored in an ordinary shell)
#   STRLEAF  program_runtime.vs: scat / scatn build one exact-size leaf with the pieces put straight in; num_leaf writes
#            its digits into one exact-size leaf (leaf_new) — three allocations a number's text became one
# Built in the clone /home/user/w/wt/tree over R5's records: the two ports re-encoded (tools/reenc.sh: census k1,
# ref-emit, parity, kernel-records; pair 13's builder b35b5bb0, the records' minter), their record directories swapped
# into a copy of R5's records, records check, the local commit, linkstream, byform-link, byform-land (SPEED-GATE).
# No corpus file changes, so no mint; no kernel.wasm/runtime.wasm source changes, so no kernel-rebuild.
# Expected ~26 min (receipts: re-encode boot 2.5 min and program_runtime 12.5 min on R1; link 6:00, land 4:04 on R4).
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r6; RN=/home/user/w/wt/renc
H=/home/user/valuescript/specs/fold-fix/race-nk
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R6-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R6 BUILD start; tree $(git -C $V log --oneline -1 | cut -c1-60)"
grep -q '__row-cget' $V/src/vs/analyzer.vs || die "clone is not R5's"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "installed builder is not pair 13's (the records' minter)"
grep -q 'ENVBIG' $K/boot.vs || { python3 $H/r6/apply_envbig_boot.py $K/boot.vs || die apply_envbig_boot; }
grep -q 'STRLEAF' $K/program_runtime.vs || { python3 $H/r6/apply_strleaf_rt.py $K/program_runtime.vs || die apply_strleaf_rt; }
for f in boot.vs program_runtime.vs; do cmp -s $K/$f /home/user/valuescript/src/vs/kernel/wasm/$f || die "clone $f differs from the branch's"; done
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
step reenc-boot 1800 bash $H/tools/reenc.sh boot vs.kernel.wasm.boot || { restore; die "reenc boot: $(grep DIE $RN/reenc-boot.log | tail -1)"; }
grep -q "REENC-DONE boot" $RN/reenc-boot.log || { restore; die "reenc boot not done"; }
step reenc-pr 3600 bash $H/tools/reenc.sh program_runtime vs.kernel.wasm.program-runtime || { restore; die "reenc program_runtime: $(grep DIE $RN/reenc-program_runtime.log | tail -1)"; }
grep -q "REENC-DONE program_runtime" $RN/reenc-program_runtime.log || { restore; die "reenc program_runtime not done"; }
grep -rqa 'STRLEAF\|leaf_new' $RN/renc-program_runtime/vs.kernel.wasm.program-runtime || say "note: the re-encoded records carry no leaf_new text (names may be numbered)"
rm -rf $D/records; cp -a $V/records $D/records
rm -rf $D/records/vs.kernel.wasm.boot $D/records/vs.kernel.wasm.program-runtime
cp -a $RN/renc-boot/vs.kernel.wasm.boot $D/records/ || { restore; die "copy boot"; }
cp -a $RN/renc-program_runtime/vs.kernel.wasm.program-runtime $D/records/ || { restore; die "copy program-runtime"; }
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R6: ENVBIG + STRLEAF over R5 (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R6 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R6-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
