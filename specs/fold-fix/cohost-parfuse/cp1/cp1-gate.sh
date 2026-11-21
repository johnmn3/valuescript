#!/bin/bash
# cp1-gate.sh <clone> <cp1-pair-dir> <nk1-dir> [runs] — CP1's gate, named in LOG.md before the pair landed:
#   1. P1 on CP1: probe_c (clojure.core/ heads) and probe_q (cohost.core/ heads) — want fold helpers >= 1 on BOTH, SUM 500500
#   2. amprobe on CP1 — unchanged (the alter-meta! value defect is not in CP1): AM-DIRECT then the ArityException
#   3. no regression: vanilla_stream.vs (sha256 a1ff1a59…, byte-identical) through `vs mesh --workers 1|4` on NK1
#      v500k and m5, CP1 (the clone) and pair 16 (/home/user/valuescript) interleaved, best of <runs>, every hash = cfast
#      (v500k 9259dd6c5f124c92, m5 4ca733e3dfa80073), the median beside the best, load1 on every row
# ONE log on stdout; every failure writes DIE. Tooling, not product code.
set -uo pipefail
C=$(cd "$1" && pwd); P=$(cd "$2" && pwd); N=$(cd "$3" && pwd); R=${4:-5}
# vs mesh runs wasm-threads/transform.py, which runs native wabt (wasm2wat): MEASURED 9:13 PM ET, without it on PATH every
# mesh run died rc 1 (FileNotFoundError: wasm2wat) on BOTH pairs
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH
command -v wasm2wat >/dev/null || { echo "DIE wasm2wat not on PATH"; exit 1; }
H=/home/user/valuescript; PR=$H/specs/fold-fix/cohost-parfuse/probes; VAN=$H/specs/fold-fix/probes/vanilla_stream.vs
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
sha(){ sha256sum "$1" 2>/dev/null | cut -c1-16; }
[ "$(sha $VAN)" = a1ff1a59b289d1e0 ] || { say "DIE vanilla_stream.vs is not a1ff1a59"; exit 1; }
K=$C/src/vs/kernel/wasm
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do
  [ -s $P/$f ] || { say "DIE pair file $f missing"; exit 1; }; cp -a $P/$f $K/$f; done
say "GATE CP1 builder $(sha $K/valuescript.wasm) core $(sha $K/valuescript-core.wasm) · control pair 16 builder $(sha $H/src/vs/kernel/wasm/valuescript.wasm) · wasmtime $(wasmtime --version | cut -d' ' -f2) · load $(cut -d' ' -f1 /proc/loadavg)"
# 1 + 2: the miniatures on CP1
G=$(mktemp -d)
if [ "${GATE_SKIP_P1:-0}" != 1 ]; then mkdir -p $G/cohost; cp $PR/probe_c.vs $PR/probe_q.vs $PR/amprobe.vs $G/; cp $PR/p1_cohost_core.vs $G/cohost/core.vs
cd $G; export VS_COMPILE_CACHE=0
for p in probe_c probe_q; do
  s=$(date +%s.%N); VS_RUNG=why $C/bin/vs compile $p.vs -o $p.wasm > $p.out 2> $p.err; rc=$?; e=$(date +%s.%N)
  h=$(grep -c -E '__line-fold|__row-' $p.names 2>/dev/null); r=$(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y $p.wasm 2>&1 | head -1)
  v=BAD; [ $rc = 0 ] && [ "${h:-0}" -ge 1 ] && [ "$r" = "SUM 500500" ] && v=OK
  say "P1 $p rc=$rc $(python3 -c "print(round($e-$s,1))")s fold-helpers=$h run=$r F1-OFF=$(cat $p.out $p.err | grep -c F1-OFF) $v"
done
$C/bin/vs run amprobe.vs > am.out 2>&1; say "AMPROBE rc=$? $(grep -E 'AM-|RUN-TRIP' am.out | cut -c1-120 | tr '\n' '|')"
fi
unset VS_COMPILE_CACHE
# 3: vanilla through vs mesh, CP1 vs pair 16, interleaved
cd $N
hashof(){ python3 -c "
import hashlib,sys;out=open(sys.argv[1]).read()
print(hashlib.sha256(''.join(l+'\n' for l in out.split('\n') if l.startswith('{') or l.startswith('stations=')).encode()).hexdigest()[:16])" "$1"; }
for d in v500k.txt m5.txt; do [ -s $d ] || { say "SKIP $d (absent)"; continue; }
  want=$([ $d = v500k.txt ] && echo 9259dd6c5f124c92 || echo 4ca733e3dfa80073)
  for w in 1 4; do
    for side in cp1 p16; do VSB=$([ $side = cp1 ] && echo $C/bin/vs || echo $H/bin/vs); $VSB mesh $VAN --workers $w -- $N/$d 250000 phases > /dev/null 2>&1; done   # warm (compile + mesh cache)
    for side in cp1 p16; do : > $G/$side.$d.$w; done
    for i in $(seq 1 $R); do for side in cp1 p16; do
      VSB=$([ $side = cp1 ] && echo $C/bin/vs || echo $H/bin/vs)
      s=$(date +%s%N); $VSB mesh $VAN --workers $w -- $N/$d 250000 phases > $G/out 2>&1; rc=$?; e=$(date +%s%N)
      hh=$(hashof $G/out); fm=$(grep -o 'fold-ms [0-9]*' $G/out | cut -d' ' -f2)
      [ $rc = 0 ] && [ "$hh" = "$want" ] || say "DIE $side $d w$w run $i rc=$rc hash=$hh"
      echo "$(( (e - s) / 1000 )) $fm $(cut -d' ' -f1 /proc/loadavg)" >> $G/$side.$d.$w
    done; done
    for side in cp1 p16; do python3 - $G/$side.$d.$w $side $d $w <<'PY'
import sys, statistics as st
rows=[l.split() for l in open(sys.argv[1]) if l.strip()]; walls=sorted(int(r[0])/1000 for r in rows); folds=sorted(int(r[1]) for r in rows if len(r)>1 and r[1].isdigit())
print(f"VANILLA {sys.argv[2]} {sys.argv[3]} w{sys.argv[4]} best {walls[0]:.1f} ms median {st.median(walls):.1f} · fold best {folds[0] if folds else '-'} median {st.median(folds) if folds else '-'} · load1 {', '.join(r[2] for r in rows)} · n={len(rows)}")
PY
    done
  done
done
say "GATE-END"
