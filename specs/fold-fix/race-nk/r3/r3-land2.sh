#!/bin/bash
# r3-land2.sh — the land of R3 again over the SAME link (link/byform.*) on an idle box: the first land STOPPED at its
# speed gate (new 7.92 s · previous 7.58 s · ratio 1.04, tolerance 1.034) with the box idle; the gate re-run standalone
# on the same landed pair and the same previous pair (r3/sg2) read new 7.80 s · previous 8.01 s · ratio 0.97 PASS — the
# previous pair's own best moved 7.58 -> 8.01 s (5.7 %) between the two. Source: the clone's HEAD (R3's commit, its author
# reset to Claude by commit-tree over the same tree). Then the pair copy and r3-chain.sh's install + bars (SKIP_BUILD=1).
# One log: logs/driver.log (appended).
set -uo pipefail
T=/home/user/w/wt/tree; K=$T/src/vs/kernel/wasm; D=/home/user/w/wt/r3
exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R3-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
C=$(git -C $T rev-parse HEAD); say "LAND-2 over link $(sha $D/link/byform.wasm | cut -c1-16), source $C, load1 $(cut -d' ' -f1 /proc/loadavg)"
mv $D/logs/byform-land.log $D/logs/byform-land-try1.log 2>/dev/null
timeout 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" > $D/logs/byform-land.log 2>&1; lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -1; tail -3 $D/logs/byform-land.log | sed 's/^/  [land] /'
say "STEP byform-land rc=$lrc"
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R3 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R3-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
SKIP_BUILD=1 bash /home/user/valuescript/specs/fold-fix/race-nk/r3/r3-chain.sh
