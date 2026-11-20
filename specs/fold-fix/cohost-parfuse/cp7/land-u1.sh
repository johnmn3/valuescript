#!/bin/bash
# land-u1.sh <work> — CP7, the records-only landing of U1 over R12 (procedure.md §3): linkstream · byform-link
# (KERNEL_KEYSTREAM=1) · byform-land against the source commit HEAD (R12 + U1 + its harvested records), then the nine
# landed files copied into src/vs/kernel/wasm. ONE log on stdout; failures write DIE.
set -uo pipefail
T=/home/user/valuescript; D=$(mkdir -p "${1:?work}" && cd "$1" && pwd); K=$T/src/vs/kernel/wasm
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp; mkdir -p $D/tmp $D/logs
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; local s=$(date +%s); timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -3 $D/logs/$n.log | cut -c1-240 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc $(( $(date +%s) - s ))s"; return $rc; }
C=$(git -C $T rev-parse HEAD); say "CP7 source $C builder $(sha256sum $K/valuescript.wasm | cut -c1-16) load $(cut -d' ' -f1 /proc/loadavg)"
[ -z "$(git -C $T status --short)" ] || die "tree not clean"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 900 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
lrc=0; step byform-land 900 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|SYMTAB' $D/logs/byform-land.log | tail -3
[ $lrc = 0 ] || die "byform-land rc=$lrc"
for f in $PAIR_FILES; do [ -s $D/link/land/$f ] || die "landed $f missing"; cp -a $D/link/land/$f $K/$f; done
say "LANDED builder $(sha256sum $K/valuescript.wasm | cut -c1-16) core $(sha256sum $K/valuescript-core.wasm | cut -c1-16); tree: $(git -C $T status --short | wc -l) changed"
say "CP7-END"
