#!/bin/bash
# r1-land2.sh — the land of R1 again over the SAME link (link/byform.*, 938a72ad) and the same source commit, on an idle
# box: try 3's land STOPPED at its speed gate (new 8.11 s · previous 7.83 s · ratio 1.04, tolerance 1.034) while this
# session ran 30 C-host timing runs on the same 4 cores (pairs 9v and 10c: a gate re-run calm on the same bytes). Then
# the pair copy and the bars, as r1-build.sh / chain-r1.sh do. One log: logs/driver.log (appended).
set -uo pipefail
T=/home/user/w/wt/tree; K=$T/src/vs/kernel/wasm; D=/home/user/w/wt/r1
exec >>$D/logs/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R1-VERDICT: FAILED - $*"; exit 1; }
sha(){ sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
C=$(git -C $T rev-parse HEAD); say "LAND-2 over link $(sha $D/link/byform.wasm | cut -c1-16), source $C, load1 $(cut -d' ' -f1 /proc/loadavg)"
mv $D/logs/byform-land.log $D/logs/byform-land-try3.log 2>/dev/null
timeout 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C" > $D/logs/byform-land.log 2>&1; lrc=$?
grep -aE 'SPEED-GATE' $D/logs/byform-land.log | tail -1; tail -3 $D/logs/byform-land.log | sed 's/^/  [land] /'
say "STEP byform-land rc=$lrc"
[ $lrc = 0 ] || die "byform-land rc=$lrc"
L=$D/link/land; rm -rf $D/pair; mkdir -p $D/pair
for f in $PAIR_FILES; do [ -s $L/$f ] || die "landed $f missing"; cp -a $L/$f $D/pair/; done
cp -a $K/kernel.wasm $K/runtime.wasm $D/pair/
say "PAIR R1 LANDED: builder $(sha $D/pair/valuescript.wasm | cut -c1-16) core $(sha $D/pair/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair/kernel.wasm | cut -c1-16) runtime $(sha $D/pair/runtime.wasm | cut -c1-16)"
echo "R1-VERDICT: LANDED $(sha $D/pair/valuescript.wasm | cut -c1-16) / $(sha $D/pair/valuescript-core.wasm | cut -c1-16)"
N=7 bash /home/user/valuescript/specs/fold-fix/race-nk/r1/r1-bars.sh
say "bars: $(grep -E 'R1-BARS-DONE|DIE' /home/user/w/runs/r1-bars.log | tail -1)"
