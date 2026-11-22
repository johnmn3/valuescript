#!/bin/bash
# land-cp16.sh <work> — CP16: a RECORDS landing of THE BIT DOOR (jit_wasm.vs + wasm/backend.vs, 655dd4212f / 13b48d079d): no
# kernel source changed, so no kernel leg. Steps, procedure.md §3: linkstream · byform-link (KERNEL_KEYSTREAM=1) · byform-land ·
# the nine files · the change's tests (bit_door, bit_ops, pkt_a2_numbers). ONE log on stdout; a failure writes DIE. The tree
# must be clean at the start and nothing may change during the link.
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
say "CP16 source $C builder $(sha256sum $K/valuescript.wasm | cut -c1-16) kernel $(sha256sum $K/kernel.wasm | cut -c1-16) load $(cut -d' ' -f1 /proc/loadavg)"
bash $T/scripts/check-procedure-current | tail -1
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
for t in bit_door bit_ops pkt_a2_numbers; do
  step test-$t 1200 bash -c 'cd "$1" && bin/vs test "test/vs/$2_test.vs"' _ "$T" "$t"
  grep -aE 'VS-TEST|Ran |FAIL|ERROR|passed|failed' $D/logs/test-$t.log | tail -4 | sed "s/^/  [$t] /"
done
say "CP16-END"
