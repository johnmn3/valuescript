#!/bin/bash
# land-cp15.sh <work> — CP15: a KERNEL landing of tally.vs's publish-arm lost-update fix (b6cea25627) with program_runtime.vs's
# WIDE TABLE (cbox_i32 → bc_wide: one permanent box per int in -1024..-1 and 4096..65535; K1 records re-encoded by
# ndefn.sh, the link takes them from records/). Steps, procedure.md §3:
# kernel-rebuild (KERNEL_KEYSTREAM=1 on the invocation, a fresh KERNEL_REBUILD_DIR, window 160) · wat2wasm · census
# (ks_lowered = K1) · the runtime leg (KERNEL_KEYSTREAM=1 kernel-module-build runtime; kept when byte-identical) ·
# linkstream · byform-link (KERNEL_KEYSTREAM=1) · byform-land · the nine files · the change's tests. ONE log on stdout;
# a failure writes DIE. The tree must be clean at the start; only kernel.wasm (and runtime.wasm if it moved) may change
# before the link, and nothing during it.
set -uo pipefail
T=/home/user/valuescript; R=$T/.work/dev-image; D=$(mkdir -p "${1:?work}" && cd "$1" && pwd); K=$T/src/vs/kernel/wasm
export TMPDIR=$D/tmp; mkdir -p $D/tmp $D/logs
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -3 $D/logs/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
[ -z "$(git -C $T status --short)" ] || die "tree not clean: the landing builds a committed source"
C=$(git -C $T rev-parse HEAD)
[ -L $R/vs ] || { mkdir -p $R && ln -sfn ../.. $R/vs; }
say "CP15 source $C builder $(sha256sum $K/valuescript.wasm | cut -c1-16) kernel $(sha256sum $K/kernel.wasm | cut -c1-16) load $(cut -d' ' -f1 /proc/loadavg)"
bash $T/scripts/check-procedure-current | tail -1
# ── the kernel leg ──
rm -rf $D/krb; mkdir -p $D/krb
step kernel-rebuild 2472 env KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krb bash $T/scripts/kernel-rebuild $D/kernel.wat 160 || die kernel-rebuild
step wat2wasm 600 wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $D/kernel.wat -o $D/kernel.wasm || die wat2wasm
wasm-objdump -x -j Export $D/kernel.wasm 2>/dev/null | grep -q '"ks_lowered"' || die "census: the rebuilt kernel.wasm is not K1"
say "CENSUS ks_lowered present (K1): kernel.wasm $(sha256sum $D/kernel.wasm | cut -c1-16) $(stat -c %s $D/kernel.wasm) B (was $(sha256sum $K/kernel.wasm | cut -c1-16))"
cmp -s $D/kernel.wasm $K/kernel.wasm && die "the rebuilt kernel is byte-identical to the installed one: the edit did not reach it"
cp -a $D/kernel.wasm $K/kernel.wasm
# ── the runtime leg ──
cp -a $K/runtime.wasm $D/runtime.before.wasm
step runtime-leg 1200 env KERNEL_KEYSTREAM=1 bash $T/scripts/kernel-module-build runtime || die runtime-leg
if cmp -s $K/runtime.wasm $D/runtime.before.wasm; then say "runtime.wasm byte-identical: kept"; else say "runtime.wasm CHANGED $(sha256sum $K/runtime.wasm | cut -c1-16)"; fi
wasm-objdump -x -j Export $K/runtime.wasm 2>/dev/null | grep -q '"ks_lowered"' || die "census: runtime.wasm is not K1"
PRE="$(git -C $T status --short)"
say "before the link: $(echo "$PRE" | tr '\n' ' ')"
# ── the link and the land ──
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$R" "$D/stream" || die linkstream
step byform-link 1800 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$R" "$D/link" "$D/stream" || die byform-link
[ "$(git -C $T status --short)" = "$PRE" ] || die "the tree changed during the link: $(git -C $T status --short | head -3 | tr '\n' ' ')"
lrc=0; step byform-land 1200 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$R" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|SYMTAB' $D/logs/byform-land.log | tail -3
[ $lrc = 0 ] || die "byform-land rc=$lrc"
for f in $PAIR_FILES; do [ -s $D/link/land/$f ] || die "landed $f missing"; cp -a $D/link/land/$f $K/$f; done
say "LANDED builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16) kernel $(sha256sum $K/kernel.wasm | cut -c1-16); tree: $(git -C $T status --short | wc -l) changed"
bash $T/scripts/check-unresolved-callees 2>&1 | tail -2 | sed 's/^/  [unresolved] /'
for t in fold_par parallel_futures par_dispatch_drain reduced_tag_tally retire_class15_proof; do
  step test-$t 1200 bash -c 'cd "$1" && bin/vs test "test/vs/$2_test.vs"' _ "$T" "$t"
  grep -aE 'VS-TEST|Ran |FAIL|ERROR|passed|failed' $D/logs/test-$t.log | tail -4 | sed "s/^/  [$t] /"
done
say "CP15-END"
