#!/bin/bash
# land-cp8.sh <work> — CP8, a kernel + records landing (procedure.md §3) of the source commit HEAD:
#   the kernel leg (sstruct.vs's shape seal): KERNEL_KEYSTREAM=1 kernel-rebuild in a fresh dir, window 160, assembled by
#   wabt 1.0.39 with the kernel's flags, the ks_lowered census (K1), runtime.wasm rebuilt K1 · linkstream · byform-link
#   (KERNEL_KEYSTREAM=1) · byform-land against HEAD · the nine landed files copied into src/vs/kernel/wasm · the change's
#   own tests (ref_meta_test, struct_value_test). The recipe is kernel-provenance.json's previous kernel leg; the link
#   and land steps are cp7/land-u1.sh's. The toolchain's <root>/vs layout is the tree's .work/dev-image (vs -> ../..).
# ONE log on stdout; failures write DIE. Kernel and pair files are left in the tree for the landing's commit.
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
say "CP8 source $C builder $(sha256sum $K/valuescript.wasm | cut -c1-16) kernel $(sha256sum $K/kernel.wasm | cut -c1-16) load $(cut -d' ' -f1 /proc/loadavg)"
bash $T/scripts/check-procedure-current | tail -1
# ── the kernel leg ──
rm -rf $D/krb
step kernel-rebuild 2400 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR="$2" vs/scripts/kernel-rebuild "$3" 160' _ "$R" "$D/krb" "$D/kernel.wat" || die kernel-rebuild
step kernel-assemble 600 wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $D/kernel.wat -o $D/kernel.wasm || die "kernel wat2wasm"
wasm-objdump -x -j Export $D/kernel.wasm 2>/dev/null | grep -q '"ks_lowered"' || die "census: kernel.wasm has no ks_lowered export (not K1)"
say "CENSUS ks_lowered present (K1) · kernel.wasm $(sha256sum $D/kernel.wasm | cut -c1-16) $(wc -c < $D/kernel.wasm) B"
cp -a $D/kernel.wasm $K/kernel.wasm
step runtime-leg 1200 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash vs/scripts/kernel-module-build runtime' _ "$R" || die "runtime leg"
say "RUNTIME runtime.wasm $(sha256sum $K/runtime.wasm | cut -c1-16) (tree change: $(git -C $T status --short src/vs/kernel/wasm/runtime.wasm | wc -l))"
# ── the pair ──
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$R" "$D/stream" || die linkstream
step byform-link 1800 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$R" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 1200 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$R" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|SYMTAB' $D/logs/byform-land.log | tail -3
[ $lrc = 0 ] || die "byform-land rc=$lrc"
for f in $PAIR_FILES; do [ -s $D/link/land/$f ] || die "landed $f missing"; cp -a $D/link/land/$f $K/$f; done
say "LANDED builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16); tree: $(git -C $T status --short | wc -l) changed"
bash $T/scripts/check-unresolved-callees 2>&1 | tail -2 | sed 's/^/  [unresolved] /'
# ── the change's own tests ──
for t in ref_meta struct_value; do
  step test-$t 1200 bash -c 'cd "$1" && bin/vs test "test/vs/$2_test.vs"' _ "$T" "$t"
  grep -aE 'VS-TEST|Ran |FAIL|ERROR' $D/logs/test-$t.log | tail -4 | sed "s/^/  [$t] /"
done
say "CP8-END"
