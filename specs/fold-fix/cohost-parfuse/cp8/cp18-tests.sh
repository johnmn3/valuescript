#!/bin/bash
# cp18-tests.sh <work> <set> — CP18's named validation on the installed pair, run under ONE flock per set (the caller
# holds /home/user/w/heavy.lock). Sets:
#   named  — the change's named test files (bin/vs test), one at a time; each VS-TEST line reported
#   bench  — the quick smoke vs CP17; vanilla_main v500k at 1 and 4 workers (answer hash = 9259dd6c5f124c92);
#            F2's acceptance: matmul 500 completes, matmul 200 peak RSS (CP17: 540 MB); the jolt compile-forms bench
set -uo pipefail
T=/home/user/valuescript/.claude/worktrees/lane-land; K=$T/src/vs/kernel/wasm
D=$(mkdir -p "${1:?work}" && cd "$1" && pwd); SET=${2:?set}; mkdir -p $D/tlogs
export PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cd $T
say "CP18 tests $SET · builder $(sha256sum $K/valuescript.wasm | cut -c1-16) · core $(sha256sum $K/valuescript-core.wasm | cut -c1-16) · load $(cut -d' ' -f1 /proc/loadavg)"
run(){ local n=$1 l=$2; shift 2; local s=$(date +%s); timeout -k 30 "$l" "$@" > $D/tlogs/$n.log 2>&1; local rc=$?; say "$n rc=$rc wall $(( $(date +%s) - s ))s load $(cut -d' ' -f1 /proc/loadavg)"; return $rc; }
hashof(){ python3 -c "
import hashlib,sys;out=open(sys.argv[1],errors='replace').read()
print(hashlib.sha256(''.join(l+'\n' for l in out.split('\n') if l.startswith('{') or l.startswith('stations=')).encode()).hexdigest()[:16])" "$1"; }
case $SET in
named)
  for t in ${CP18_TESTS:-splice_real_site agg_stage_splice pscr_agg fold_par fold_site small_vector_tuple door_tuple d2_stream_alloc pkt_a6b_java_io eve_host_macro_route reduced_tag_tally retire_class15_proof bit_door aget_inline tatwd_u2_kernel_rows tatwd_u3_view auto_par_scan reduce_range_long nested_anon_fn threading_qualified_heads tatwd_d3_bars canonical_form blob_enc shape_list net_walk tl_01b_blob_roundtrip src_registry pkt_a2_numbers}; do
    run test-$t 1500 bin/vs test "test/vs/${t}_test.vs"
    grep -aE 'VS-TEST' $D/tlogs/test-$t.log | tail -2 | cut -c1-240 | sed "s/^/  [$t] /"
    grep -aqE 'VS-TEST' $D/tlogs/test-$t.log || grep -aE 'FAIL|ERROR|rror|trap|resident' $D/tlogs/test-$t.log | head -3 | cut -c1-240 | sed "s/^/  [$t] /"
  done ;;
bench)
  mkdir -p $T/.work/a; [ -s $T/.work/a/v500k.txt ] || cp /home/user/work/nk1/v500k.txt $T/.work/a/v500k.txt
  P=specs/fold-fix/probes/vanilla_main.vs
  for w in 1 4 1 4; do
    VS_MESH_PREOPEN=$T run vanilla-w$w 2400 bin/vs mesh $P --workers $w -- .work/a/v500k.txt 20000 phases
    say "  vanilla_main w$w hash $(hashof $D/tlogs/vanilla-w$w.log) (want 9259dd6c5f124c92) · $(grep -ao 'fold-ms [0-9]*' $D/tlogs/vanilla-w$w.log | tail -1)"
  done
  for n in 200 500; do
    run matmul-$n 1800 python3 -c "
import resource, subprocess, sys, time
t = time.time(); rc = subprocess.run(['bin/vs', 'run', 'bench/plb2/matmul.vs', sys.argv[1]]).returncode
print(f'MATMUL n={sys.argv[1]} rc={rc} wall={time.time()-t:.1f}s peak-rss={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss/1024:.0f} MB', flush=True)" $n
    grep -a 'MATMUL' $D/tlogs/matmul-$n.log | sed 's/^/  /'; grep -av MATMUL $D/tlogs/matmul-$n.log | tail -2 | cut -c1-200 | sed 's/^/  [out] /'
  done
  run quick-smoke 1200 bash bench/geomean/quick-smoke.sh cp18
  tail -14 $D/tlogs/quick-smoke.log | sed 's/^/  [smoke] /'
  q=$(ls -t bench/quick/runs-quick-cp18-*.json 2>/dev/null | head -1); [ -n "$q" ] && python3 bench/geomean/quick-compare.py bench/quick/runs-quick-cp17-2026-11-22.json "$q" 2>&1 | tail -12 | sed 's/^/  [vs-cp17] /'
  run jolt-compile-forms 3600 bin/vs run bench/jolt/compile_forms.clj
  grep -aE 'mean|RUN-TRIP|resident|rror|deftest' $D/tlogs/jolt-compile-forms.log | head -6 | cut -c1-260 | sed 's/^/  [compile-forms] /' ;;
esac
say "TESTS-$SET-END"
