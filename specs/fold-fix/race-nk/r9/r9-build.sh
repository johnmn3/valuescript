#!/bin/bash
# r9-build.sh — RACE-NK pair R9 (change list FROZEN: r9/CHANGES.md): program_runtime $hc_kind · eve.vs slot_store (a
# KERNEL input) · U4b (analyzer + core: the record-valued flat fold) · U3 (a) + (b) (core + analyzer: eve on VS).
# docs/procedure.md §3 with a kernel input changed: kernel-rebuild (K1, fresh dir) → wat2wasm → census ks_lowered →
# kernel-module-build runtime (K1) → census → re-encode program_runtime (tools/reenc.sh) → mint analyzer + core
# (serial, the records' minter b35b5bb0) → records check → local commit → linkstream → byform-link → byform-land.
# Built in the clone /home/user/w/wt/tree over R8's records (its head d661233cc). Leashes: 2× each price row
# (prices.tsv: kernel-rebuild 1,236 s; the others as r8-build.sh). Everything tracked by the caller; nothing detached.
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r9; RN=/home/user/w/wt/renc
H=/home/user/valuescript/specs/fold-fix/race-nk; B=/home/user/valuescript
mkdir -p $D/logs $D/tmp; exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
SRCS="analyzer.vs core.vs kernel/wasm/program_runtime.vs kernel/wasm/eve.vs"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R9-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
say "R9 BUILD start; clone $(git -C $V log --oneline -1 | cut -c1-60); branch $(git -C $B log --oneline -1 | cut -c1-60)"
git -C $V log -1 --format=%s | grep -q '^R8: U1' || die "clone is not R8's source commit"
[ "$(sha $K/valuescript.wasm | cut -c1-8)" = b35b5bb0 ] || die "clone's builder is not pair 13's (the records' minter)"
for f in $SRCS; do cp -a $B/src/vs/$f $V/src/vs/$f || die "copy $f"; done
cp -a $B/scripts/vs-wasm-leg $V/scripts/vs-wasm-leg || die "copy vs-wasm-leg"
for f in $SRCS; do cmp -s $V/src/vs/$f $B/src/vs/$f || die "clone $f differs from the branch's"; done
# ── the kernel leg (KERNEL_KEYSTREAM=1 on the invocation itself, a fresh rebuild dir) ──
# the kernel sources' stamp: a finished rebuild over the same sources and builder is reused (run 1, 11:11 AM ET, built it;
# its census then failed on the check's own pipe — grep -q's early exit SIGPIPEs wasm-objdump under pipefail)
KST=$(cat $V/src/vs/kernel/wasm/*.vs $K/valuescript.wasm | sha256sum | cut -c1-32)
if [ -s $D/kernel.wasm ] && [ "$(cat $D/kernel.stamp 2>/dev/null)" = "$KST" ]; then say "kernel-rebuild: reused ($KST)"; else
rm -rf $D/krebuild; mkdir -p $D/krebuild
step kernel-rebuild 2600 env KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krebuild bash $V/scripts/kernel-rebuild $D/kernel.wat || die "kernel-rebuild"
[ -s $D/kernel.wat ] || die "kernel-rebuild wrote no WAT"
step kernel-wat2wasm 600 wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $D/kernel.wat -o $D/kernel.wasm || die "wat2wasm kernel"
grep -aq ks_lowered $D/kernel.wasm || die "kernel census: no ks_lowered (a plaintext kernel)"
echo "$KST" > $D/kernel.stamp; fi
[ -s $D/kernel.r8.wasm ] || cp -a $K/kernel.wasm $D/kernel.r8.wasm; cp -a $D/kernel.wasm $K/kernel.wasm
say "kernel: K1 (ks_lowered) $(sha $K/kernel.wasm | cut -c1-16) (R8's 533eb89131d4cc57)"
# ── the runtime leg ──
[ -s $D/runtime.r8.wasm ] || cp -a $K/runtime.wasm $D/runtime.r8.wasm
step runtime-build 1200 env KERNEL_KEYSTREAM=1 bash $V/scripts/kernel-module-build runtime || { cp -a $D/kernel.r8.wasm $K/kernel.wasm; die "kernel-module-build runtime"; }
grep -aq ks_lowered $K/runtime.wasm || die "runtime census: no ks_lowered"
say "runtime: K1 $(sha $K/runtime.wasm | cut -c1-16) (R8's 7173432cf1c34fae)"
# ── core_vars pinned for the mint (as r8), restored after ──
cp -a $V/src/vs/core_vars.vs $D/core_vars.keep.vs
SB=$(git -C $V log --format=%H --grep='^repro-pair6' -1); [ -n "$SB" ] || die "no repro-pair6 commit"
git -C $V show "$SB:src/vs/core_vars.vs" > $V/src/vs/core_vars.vs || die "core_vars pin"
restore(){ cp -a $D/core_vars.keep.vs $V/src/vs/core_vars.vs; }
# ── the program-runtime port re-encoded first (the mint's tree check reads its records) ──
step reenc-pr 3600 bash $H/tools/reenc.sh program_runtime vs.kernel.wasm.program-runtime || { restore; die "reenc program_runtime: $(grep DIE $RN/reenc-program_runtime.log | tail -1)"; }
grep -q "REENC-DONE program_runtime" $RN/reenc-program_runtime.log || { restore; die "reenc program_runtime not done"; }
rm -rf $D/records $D/mint-work; cp -a $V/records $D/records
rm -rf $D/records/vs.kernel.wasm.program-runtime
cp -a $RN/renc-program_runtime/vs.kernel.wasm.program-runtime $D/records/ || { restore; die "copy program-runtime"; }
step mint-an-core 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/analyzer.vs=src/vs/analyzer.vs src/vs/core.vs=src/vs/core.vs' _ "$T" "$D/mint-work" "$D/records" || { restore; die "mint analyzer+core: $(grep -a 'E \|Unable\|FAIL' $D/logs/mint-an-core.log | head -3 | tr '\n' '|' | cut -c1-400)"; }
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$T" "$D/records"
grep -a "^RECORDS-CHECK:" $D/logs/records-check.log | cut -c1-200
grep -aq "stale 0" $D/logs/records-check.log && grep -aq "doubled 0" $D/logs/records-check.log || { restore; grep -a "STALE" $D/logs/records-check.log | head -8; die "records check not clean"; }
rm -rf $V/records; cp -a $D/records $V/records; restore
grep -q 'fold-cache-arm!' $V/src/vs/core_vars.vs || die "W12 roster row not restored"
cd $V; git add -A -- src test scripts records; for f in $PAIR_FILES; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "R9: hc_kind, eve.vs slot_store (kernel), U4b, U3 (a)+(b), over R8 (local)"; C=$(git rev-parse HEAD); say "source commit $C"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -2
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R9 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R9-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
