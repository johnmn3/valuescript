#!/bin/bash
# r10-reland.sh — R10's land again over the SAME link (run 1, 8:55 PM ET: `FATAL members vs/src/vs/reader.vs` — the land's
# manifest tool, compiled from the tree by the INSTALLED pair (R9D) through the tree's MERGED launcher, trips at
# vs.file/read-file on any file; the same tool compiled by R9D through R9D's launcher (0625311c4:scripts/vs-wasm-leg) runs
# right). A bootstrap: the merged launcher's dialect rules (the :vs feature always on) want the pair it lands with. The
# land's tools are compiled by the previous toolchain — R9D's pair AND R9D's launcher — swapped in for the land step only
# and restored after; the launcher is no corpus file (the source commit, the manifest's record, is unchanged).
set -uo pipefail
T=/home/user/w/wt/tree; V=$T; K=$V/src/vs/kernel/wasm; D=/home/user/w/wt/r10
exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R10-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; tail -4 $D/logs/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
C=$(git -C $V rev-parse HEAD); git -C $V log -1 --format=%s | grep -q '^R10: ' || die "clone is not at R10's source commit"
[ -s $D/link/byform.wasm ] || die "no R10 link"
cp -a $V/scripts/vs-wasm-leg $D/vs-wasm-leg.merged
git -C $V show 0625311c4:scripts/vs-wasm-leg > $V/scripts/vs-wasm-leg || die "R9D launcher"
restore(){ cp -a $D/vs-wasm-leg.merged $V/scripts/vs-wasm-leg; say "merged launcher restored"; }
trap restore EXIT
say "R10 RE-LAND: R9D's launcher for the land's tools; link $(sha $D/link/byform.wasm | cut -c1-16); source commit $C"
lrc=0; step byform-land-2 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" || lrc=$?
grep -aE 'SPEED-GATE|FATAL' $D/logs/byform-land-2.log | tail -2
restore; trap - EXIT
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R10 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R10-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
