#!/bin/bash
# compile-emitted.sh <prog.vs> — compile an emitted cohost-on-VS program with the installed vs (VS_RUNG=why: the fold census),
# cohost's sources read as :vs (VS_HOST_ROOTS). ONE log on stdout; failures write DIE.
set -uo pipefail
P=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); B=${P%.vs}; V=/home/user/valuescript; CS=/home/user/wt/cohost-main/src
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH VS_HOST_ROOTS=$CS VS_CLJ_ROOTS=$CS VS_COMPILE_WINDOW_BYTES=${VS_COMPILE_WINDOW_BYTES:-120000} VS_JAVA_QUOTED=0
say "COMPILE $(basename $P) sha=$(sha256sum $P | cut -c1-16) builder=$(sha256sum $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) cohost=$(git -C $CS rev-parse --short=9 HEAD) load=$(cut -d' ' -f1 /proc/loadavg)"
cd "$(dirname "$P")"; s=$(date +%s)
VS_RUNG=why $V/bin/vs compile "$(basename $P)" -o "$B.wasm" > "$B.out" 2> "$B.err"; rc=$?
say "COMPILE rc=$rc $(( $(date +%s) - s ))s wasm=$(ls -l "$B.wasm" 2>/dev/null | awk '{print $5}')B"
grep -a -c -E '__line-fold|__row-' "$B.err" "$B.out" 2>/dev/null | sed 's/^/  helpers /'
grep -a -E 'ROW|F1|fold|rung' "$B.err" | sort | uniq -c | sort -rn | head -15 | cut -c1-220
[ $rc = 0 ] || { say "DIE compile rc=$rc"; grep -a -E '^X |^E |Unable|rror' "$B.err" "$B.out" | sort | uniq -c | sort -rn | head -12 | cut -c1-260; exit 1; }
say "COMPILE-END"
