#!/bin/bash
# r9-dev.sh — U3's end-to-end check on R9: link the redef DEV IMAGE of R9's records (THE SESSION's image), then compile
# eve's flat1.vs in THE SESSION exactly as U3 measured R8 (U3.md 2:41 AM ET): VS_CLI_HOST=embed VS_CLI_COMPILE=session
# VS_COMPILE_WINDOW_BYTES=1 VALUESCRIPT_PATH=<dev image> VS_SESSION_KEEP=1, eve at 036644a5c8 (the R8 run's eve: :vs row
# portable), fresh TMPDIR. R8 baseline: 746 prelude forms, 4 vs.core/cons-cell E rows, unreachable at form 749 (274 s).
# Expected on R9: no cons-cell E rows, past 749 — and a stop at (b') (a variadic user macro), named in the rows.
L=/home/user/w/runs/r9-dev.log; : > $L
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
T=/home/user/w/wt/tree; D=/home/user/w/wt/dev9; S=${R9DIR:-/home/user/w/wt/r9c}/stream; B=/home/user/valuescript
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH VS_PROCEDURE_STALE_OK=1
[ -d $S ] || { say "DIE no R9 stream"; exit 1; }
rm -rf $D; mkdir -p /home/user/w/wt/dev9-tmp
say "DEV9 link start (redef over R9's stream)"
(cd $T && TMPDIR=/home/user/w/wt/dev9-tmp BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 timeout 1200 vs/toolchain/byform-link $D $S) > /home/user/w/wt/dev9.log 2>&1; rc=$?
say "DEV9 link rc=$rc · $(grep -a 'byform VALID\|ARM-CHECK\|UNRESOLVED-CALLEES' /home/user/w/wt/dev9.log | tr '\n' '|' | cut -c1-400)"
[ $rc = 0 ] && [ -s $D/byform.wasm ] || exit 1
X=/home/user/w/runs/r9-flat1; rm -rf $X; mkdir -p $X/tmp
say "FLAT1 start (image $(sha256sum $D/byform.wasm | cut -c1-16))"
t0=$(date +%s)
(cd $B/specs/fold-fix/race-nk/eve && TMPDIR=$X/tmp VS_EVE_ROOT=/home/user/w/eve-base VS_CLI_HOST=embed VS_CLI_COMPILE=session VS_COMPILE_WINDOW_BYTES=1 VALUESCRIPT_PATH=$D/byform.wasm VS_SESSION_KEEP=1 timeout 1500 bash $B/scripts/vs-wasm-leg --cli compile flat1.vs -o $X/flat1.wasm) > $X/flat1.log 2>&1; rc=$?
say "FLAT1 rc=$rc in $(( $(date +%s) - t0 )) s · E rows: $(grep -ac '^E ' $X/flat1.log) · cons-cell: $(grep -ac 'cons-cell' $X/flat1.log) · trap: $(grep -a 'trapped\|unreachable' $X/flat1.log | head -2 | tr '\n' '|' | cut -c1-300)"
say "FLAT1 kept rows: $(ls -d $X/tmp/vs-session-compile.* 2>/dev/null | head -1)"
say "R9-DEV DONE"
