#!/bin/bash
# mesh-run.sh <prog.vs> <nk1-dir> — a program measured THROUGH `vs mesh` on the installed pair: one warm call compiles it
# (VS_RUNG=why + VS_ROW_TRACE=1: the fold census on the compile's stderr; cohost's sources read as :vs), then NK1 v500k and
# m5 at 1 and 4 workers, 3 runs each, COLD (VS_MESH_FOLD=0: no fold store, every run folds), best and median, every
# answer hash = cfast's (v500k 9259dd6c5f124c92, m5 4ca733e3dfa80073), load1 on every row. Every call carries the same
# switches, so the warm call's compile is the one the runs reuse (THE MESH RUN CACHE keys on them). ONE log on stdout;
# failures write DIE. (The session compile was tried first and dropped: it LOADS a program's top-level defs — MEASURED
# 4:48 PM ET 11-17, vanilla's (slurp file) ran at compile time with the session's own args.)
set -uo pipefail
P=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); B=${P%.vs}; N=$(cd "${2:?nk1 dir}" && pwd); V=/home/user/valuescript; CS=/home/user/wt/cohost-main/src
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
hashof(){ python3 -c "
import hashlib,sys;out=open(sys.argv[1]).read()
print(hashlib.sha256(''.join(l+'\n' for l in out.split('\n') if l.startswith('{') or l.startswith('stations=')).encode()).hexdigest()[:16])" "$1"; }
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH VS_HOST_ROOTS=$CS VS_CLJ_ROOTS=$CS VS_JAVA_QUOTED=0 VS_RUNG=why VS_ROW_TRACE=1
K=$V/src/vs/kernel/wasm
say "MESH-RUN $(basename $P) sha=$(sha256sum $P | cut -c1-16) builder=$(sha256sum $K/valuescript.wasm | cut -c1-16) core=$(sha256sum $K/valuescript-core.wasm | cut -c1-16) cohost=$(git -C $CS rev-parse --short=9 HEAD) wasmtime $(wasmtime --version | cut -d' ' -f2) load=$(cut -d' ' -f1 /proc/loadavg)"
cd "$(dirname "$P")"; s=$(date +%s)
VS_MESH_FOLD=0 timeout 5400 $V/bin/vs mesh "$P" --workers 1 -- $N/v500k.txt 250000 phases > "$B.warm.out" 2> "$B.warm.err"; rc=$?
say "WARM (compile + first run) rc=$rc $(( $(date +%s) - s ))s hash $(hashof "$B.warm.out")"
grep -ah -E 'VS_ROW_TRACE|RUNG-OFF|SCOPE-OPEN' "$B.warm.err" "$B.warm.out" | sort | uniq -c | sort -rn | head -24 | cut -c1-240 | sed 's/^/  CENSUS /'
[ $rc = 0 ] || { say "DIE warm rc=$rc"; grep -a -E '^X |^E |Unable|rror|trap|wall' "$B.warm.err" "$B.warm.out" | sort | uniq -c | sort -rn | head -12 | cut -c1-260; exit 1; }
for d in v500k.txt m5.txt; do [ -s $N/$d ] || { say "SKIP $d (absent)"; continue; }
  want=$([ $d = v500k.txt ] && echo 9259dd6c5f124c92 || echo 4ca733e3dfa80073)
  for w in 1 4; do ts=""
    for i in 1 2 3; do
      s=$(date +%s%N); VS_MESH_FOLD=0 $V/bin/vs mesh "$P" --workers $w -- $N/$d 250000 phases > "$B.run" 2>&1; rc=$?; e=$(date +%s%N)
      hh=$(hashof "$B.run"); fm=$(grep -ao 'fold-ms [0-9]*' "$B.run" | cut -d' ' -f2)
      [ $rc = 0 ] && [ "$hh" = "$want" ] || { say "DIE $d w$w run $i rc=$rc hash=$hh (want $want)"; grep -av '^{' "$B.run" | tail -3 | cut -c1-240; }
      ts="$ts $(( (e-s)/1000000 ))"; say "  $d w$w run $i wall $(( (e-s)/1000000 )) ms fold-ms ${fm:-?} hash $hh load $(cut -d' ' -f1 /proc/loadavg)"
    done
    say "MESH $d w$w best $(echo $ts | tr ' ' '\n' | sort -n | head -1) ms median $(echo $ts | tr ' ' '\n' | sort -n | sed -n 2p) ms (cold, N=3)"
  done
done
say "MESH-RUN-END"
