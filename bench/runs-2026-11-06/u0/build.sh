#!/bin/bash
# Unit 0 measurer (cspeed/PLAN.md §3 Unit 0, items 5-6 + the done-bar table): compile every program the table times, on
# the current pair, one at a time, then thread-transform it for vs-mesh. Tooling, bash.
# Binaries: /home/user/b1work/u0m/ (outside the repo). Logs: runs/build/<name>.{compile,transform}.log.
set -u -o pipefail
R=/home/user/wt-1brc; V=$R/vs; W=/home/user/b1work; B=$W/u0m; U=$V/bench/runs-2026-11-06/u0; L=$U/runs/build
mkdir -p $B $L
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
echo "$(ts) ET pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) load $(cut -d' ' -f1-3 /proc/loadavg)"
srcs=(
  "bench_mmap $V/bench/1brc/bench_mmap.vs"
  "bench_stream $V/bench/1brc/bench_stream.vs"
  "bench_mmap_p $W/fastpath/bench_mmap_p.vs"
  "vanilla_1brc $V/bench/1brc/vanilla_1brc.vs"
  "vanilla_fuseonly_1brc $U/vanilla_fuseonly_1brc.vs"
  "vanilla_fused_1brc $U/vanilla_fused_1brc.vs"
  "vanilla_rung_1brc $U/vanilla_rung_1brc.vs"
  "vanilla_inplace_1brc $U/vanilla_inplace_1brc.vs"
  "vanilla_f5_1brc_loop $U/vanilla_f5_1brc_loop.vs"
  "vanilla_f5_1brc_reduce $U/vanilla_f5_1brc_reduce.vs"
  "door_bench $U/door_bench.vs"
)
for s in "${srcs[@]}"; do set -- $s; n=$1; src=$2
  cp $src $B/$n.vs; sha=$(sha256sum < $src | cut -c1-16)
  t0=$EPOCHREALTIME
  ( cd $V && timeout 300 bash scripts/vs-wasm-leg --cli compile $B/$n.vs -o $B/$n.wasm ) > $L/$n.compile.log 2>&1; rc=$?
  echo "$(ts) COMPILE $n src=$src src_sha=$sha rc=$rc ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) size=$(wc -c < $B/$n.wasm 2>/dev/null) gaps=$(grep -cE '^(V [0-9]+ 0 |G )' $L/$n.compile.log)"
  [ $rc = 0 ] || continue
  [ $n = door_bench ] && continue
  python3 -I $V/wasm-threads/transform.py $B/$n.wasm $B/$n.names $B/$n.threads.wasm > $L/$n.transform.log 2>&1
  echo "$(ts) TRANSFORM $n rc=$? size=$(wc -c < $B/$n.threads.wasm 2>/dev/null)"
done
echo "$(ts) BUILD-DONE"
