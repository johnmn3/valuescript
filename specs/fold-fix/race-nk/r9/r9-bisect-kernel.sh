#!/bin/bash
# r9-bisect-kernel.sh — DIAGNOSTIC (never installed): R9's records linked over R8's kernel.wasm, then landed, to tell
# whether R9's land fault (the builder's own `core drop` traps: out of bounds at 0x64656b63, "cked" read as an address)
# is the kernel edit (eve.vs slot_store) or the corpus (U3 / U4b / $hc_kind). The clone's kernel.wasm is swapped for
# R8's for the link only and put back after.
set -uo pipefail
T=/home/user/w/wt/tree; K=$T/src/vs/kernel/wasm; D=/home/user/w/wt/r9; X=/home/user/w/wt/r9b
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
mkdir -p $X; exec >>$X/bisect.log 2>&1
cp -a $K/kernel.wasm $X/kernel.r9.wasm; cp -a $D/kernel.r8.wasm $K/kernel.wasm
say "BISECT: kernel swapped to R8's $(sha256sum $K/kernel.wasm | cut -c1-16); link over R9's stream"
rm -rf $X/link
(cd $T && KERNEL_KEYSTREAM=1 timeout 1800 vs/toolchain/byform-link $X/link $D/stream) > $X/link.log 2>&1; lrc=$?
cp -a $X/kernel.r9.wasm $K/kernel.wasm; say "kernel restored $(sha256sum $K/kernel.wasm | cut -c1-16); link rc=$lrc"
[ $lrc = 0 ] || { say "BISECT-VERDICT: link failed"; exit 1; }
C=$(git -C $T rev-parse HEAD)
(cd $T && timeout 1800 vs/toolchain/byform-land $X/link $C) > $X/land.log 2>&1; rc=$?
say "land rc=$rc · $(grep -a 'FATAL\|SPEED-GATE' $X/land.log | tail -2 | tr '\n' '|' | cut -c1-300)"
if grep -aq "FATAL the core verb" $X/land.log; then say "BISECT-VERDICT: R8 kernel + R9 corpus ALSO faults in the core verb -> the CORPUS"; 
elif [ -s $X/link/land/valuescript-core.wasm ] || grep -aq "core wrote" $X/land.log; then say "BISECT-VERDICT: R8 kernel + R9 corpus passes the core verb -> the KERNEL edit";
else say "BISECT-VERDICT: inconclusive (rc $rc)"; fi
