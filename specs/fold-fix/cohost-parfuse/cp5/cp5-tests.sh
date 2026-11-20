#!/bin/bash
# cp5-tests.sh <nk1-dir> — the tests CP5c's change names, on the installed pair (/home/user/valuescript): the vs-cohost line's
# struct / reader / swap tests (`vs test`), CP4's doseq gate, U1's probe (F1 still arms on cohost.core's spelling), and the 1brc
# regression check — vanilla_stream.vs (a1ff1a59…, byte-identical) through `vs mesh` on NK1 v500k and m5, 1 and 4 workers,
# best of 3 with the median beside it, every answer hash = cfast's (v500k 9259dd6c5f124c92, m5 4ca733e3dfa80073), load1 on
# every row. ONE log on stdout; failures write DIE (and the run goes on to measure the rest).
set -uo pipefail
H=/home/user/valuescript; N=$(cd "${1:?nk1 dir}" && pwd); PR=$H/specs/fold-fix/cohost-parfuse/probes; VAN=$H/specs/fold-fix/probes/vanilla_stream.vs
export PATH=/root/.local/opt/wabt-1.0.39/bin:$PATH
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
sha(){ sha256sum "$1" 2>/dev/null | cut -c1-16; }
hashof(){ python3 -c "
import hashlib,sys;out=open(sys.argv[1]).read()
print(hashlib.sha256(''.join(l+'\n' for l in out.split('\n') if l.startswith('{') or l.startswith('stations=')).encode()).hexdigest()[:16])" "$1"; }
[ "$(sha $VAN)" = a1ff1a59b289d1e0 ] || { say "DIE vanilla_stream.vs is not a1ff1a59"; exit 1; }
K=$H/src/vs/kernel/wasm
say "CP5c TESTS builder $(sha $K/valuescript.wasm) core $(sha $K/valuescript-core.wasm) kernel $(sha $K/kernel.wasm) · wasmtime $(wasmtime --version | cut -d' ' -f2) · load $(cut -d' ' -f1 /proc/loadavg)"
# 1. the named vs tests
cd $H
for t in test/vs/struct_value_test.vs test/vs/struct_value_digest_test.vs test/vs/reader_cond_vs_feature_test.vs test/vs/swap_non_atom_pin_test.vs; do
  [ -f $t ] || { say "TEST $t absent"; continue; }
  timeout 600 bin/vs test $t > /tmp/cp5t.out 2>&1; rc=$?
  say "TEST $(basename $t) rc=$rc $(grep -aE 'VS-TEST:|passed|failed|FAIL' /tmp/cp5t.out | tail -2 | tr '\n' '|' | cut -c1-200)"
  [ $rc = 0 ] || { say "DIE test $(basename $t) rc=$rc"; grep -aE 'FAIL|expected|actual|Error|rror|trap|WALL|wall' /tmp/cp5t.out | head -8 | cut -c1-240 | sed 's/^/    /'; cp /tmp/cp5t.out /tmp/cp5t-$(basename $t).out; }
done
# 2 + 3. the doseq gate; U1's probe
G=$(mktemp -d); cp $PR/doseq_destr.vs $PR/probe_q.vs $G/; mkdir -p $G/cohost; cp $PR/p1_cohost_core.vs $G/cohost/core.vs; cd $G   # probe_q requires its cohost.core stub (cp1-gate.sh)
timeout 300 $H/bin/vs run doseq_destr.vs > d.out 2>&1; say "GATE doseq rc=$? $(tr '\n' '|' < d.out | cut -c1-300)"
VS_COMPILE_CACHE=0 VS_RUNG=why timeout 600 $H/bin/vs compile probe_q.vs -o probe_q.wasm > q.out 2> q.err; rc=$?
h=$(grep -c -E '__line-fold|__row-' probe_q.names 2>/dev/null); r=$(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y probe_q.wasm 2>&1 | head -1)
say "U1 probe_q rc=$rc fold-helpers=${h:-0} run=$r $([ $rc = 0 ] && [ "${h:-0}" -ge 1 ] && echo OK || echo BAD)"
# 4. vanilla through vs mesh
cd $N
for d in v500k.txt m5.txt; do [ -s $d ] || { say "SKIP $d (absent)"; continue; }
  want=$([ $d = v500k.txt ] && echo 9259dd6c5f124c92 || echo 4ca733e3dfa80073)
  for w in 1 4; do
    $H/bin/vs mesh $VAN --workers $w -- $N/$d 250000 phases > /dev/null 2>&1   # warm (compile + mesh cache)
    ts=""; for i in 1 2 3; do
      s=$(date +%s%N); $H/bin/vs mesh $VAN --workers $w -- $N/$d 250000 phases > /tmp/cp5m.out 2>&1; rc=$?; e=$(date +%s%N)
      hh=$(hashof /tmp/cp5m.out); fm=$(grep -o 'fold-ms [0-9]*' /tmp/cp5m.out | cut -d' ' -f2)
      [ $rc = 0 ] && [ "$hh" = "$want" ] || say "DIE $d w$w run $i rc=$rc hash=$hh (want $want)"
      ts="$ts $(( (e-s)/1000000 ))"; say "  $d w$w run $i wall $(( (e-s)/1000000 )) ms fold-ms ${fm:-?} hash $hh load $(cut -d' ' -f1 /proc/loadavg)"
    done
    say "MESH $d w$w best $(echo $ts | tr ' ' '\n' | sort -n | head -1) ms median $(echo $ts | tr ' ' '\n' | sort -n | sed -n 2p) ms"
  done
done
say "CP5c-TESTS-END"
