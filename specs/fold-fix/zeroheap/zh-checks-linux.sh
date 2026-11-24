#!/bin/bash
# zh-checks-linux.sh — after ZH lands (wzh): the proof rows, each with its VS_ZH=0 control on the SAME pair.
# (0) heap allocations (vs.memstat lap!) of the alloc probes and of vanilla's fold (measurement copy), ZH on vs off;
# (1) the PLAIN vanilla_stream.vs (922d1f63a): ARM count, m5 / v500k at 1w / 4w hashed vs cfast, ZH on vs off, and the
#     same with ROW off (VS_F6=0: the general path ZH rewrites), timed rows only behind the calm gate (load1 < 3);
# (2) the battery, ZH on, then VS_ZH=0 (the control: the same pair with the pass off). nice 10 by the caller.
set -u; R=/workspace/jobs/vol/1brc; W=${ZH_W:-$R/wzh}; D=$W/delta; V=$W/tree/vs; H=$(cd "$(dirname "$0")" && pwd)
FF=$H/..; LAD=$FF/pair7/pair7-ladder.sh; [ -f "$LAD" ] || LAD=$R/valuescript/specs/fold-fix/pair7/pair7-ladder.sh
PR=$R/valuescript/specs/fold-fix/probes; ZP=$H/probes
export PAIR7_BENCH=$W/bench VL_RUN_CAP=600 VL_COMPILE_CAP=900; B=$PAIR7_BENCH; mkdir -p $B/bin $B/runs
for f in v500k.txt m5.txt cfast; do [ -e $B/$f ] || ln $R/w13/bench/$f $B/$f 2>/dev/null || cp -p $R/w13/bench/$f $B/$f; done
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
calm(){ local n=0; while awk '{exit !($1>=3)}' /proc/loadavg; do [ $n -ge 120 ] && { echo "$(ts) CALM-GATE: not calm after 60 min (load1 $(cut -d' ' -f1 /proc/loadavg)); rows below are NOT timing rows"; return 1; }
  [ $((n % 10)) = 0 ] && echo "$(ts) calm gate: load1 $(cut -d' ' -f1 /proc/loadavg), waiting"; n=$((n+1)); sleep 30; done; return 0; }
WT="-W threads=y,shared-memory=y,exceptions=y,multi-memory=y -S threads=y"
echo "pair: $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) kernel $(sha256sum < $V/src/vs/kernel/wasm/kernel.wasm | cut -c1-16)"
echo "== (0) heap allocations: ZH on vs VS_ZH=0"
for zh in 1 0; do for p in freq_p freq_t vec_p vec_t merge_p merge_t sem_q vanilla_stream_lap; do
  t=$p-zh$zh; ( cd $V && VS_ZH=$zh VS_COMPILE_CACHE=0 timeout 900 ./bin/vs compile $ZP/$p.vs -o $B/bin/$t.wasm ) > $B/runs/build-$t.log 2>&1 || { echo "$(ts) $t COMPILE-FAIL $(tail -2 $B/runs/build-$t.log | tr '\n' ' ' | cut -c1-300)"; continue; }
  zhn=$(grep -c '__zh' $B/bin/$t.names 2>/dev/null); arm=$(grep -c '__row-run' $B/bin/$t.names 2>/dev/null)
  if [ $p = vanilla_stream_lap ]; then args="$B/m5.txt 250000 phases"; else args=200000; fi
  out=$(cd $B/bin && timeout 600 wasmtime run $WT --dir $B $t.wasm -- $args 2>/dev/null)
  echo "$(ts) ALLOC $t __zh-names=$zhn __row-run=$arm | $(echo "$out" | grep -aE '^RESULT|^ALLOCS|^MAIN|^[A-H] ' | tr '\n' ' ' | cut -c1-400)"
  [ $p = vanilla_stream_lap ] && echo "   hash $(echo "$out" | grep -aE '^\{|^stations=' | sha256sum | cut -c1-16)"
done; done
echo "== (1) PLAIN vanilla_stream.vs: ZH on / off, ROW on / off (VS_F6=0)"
for d in m5 v500k; do for w in 1 4; do bash $LAD ref $B/$d.txt $w | tail -1; done; done
for cfg in "vz1:VS_ZH=1" "vz0:VS_ZH=0" "vz1r0:VS_ZH=1 VS_F6=0" "vz0r0:VS_ZH=0 VS_F6=0"; do
  t=${cfg%%:*}; e=${cfg#*:}; ( export $e; bash $LAD build $t $V $PR/vanilla_stream.vs | tail -1 )
  echo "ARM $t ($e): $(grep -c '__row-run' $B/bin/$t.names 2>/dev/null) __row-run · $(grep -c '__zh' $B/bin/$t.names 2>/dev/null) __zh names"
  calm || true
  for d in m5 v500k; do for w in 1 4; do bash $LAD run $t $V $B/$d.txt $w 250000 phases | tail -1 | cut -c1-260; done; done
done
echo "== (2) battery: ZH on, then VS_ZH=0"
[ -d "$D/base-tree/vs" ] || { cp -a "$R/wvs10/pair10-delta/base-tree" "$D/base-tree" || { echo "FAIL base-tree copy"; exit 1; }; }
[ -d "$D/orig-tests" ] || cp -a "$R/wvs10/pair10-delta/orig-tests" "$D/orig-tests" || { echo "FAIL orig-tests copy"; exit 1; }
[ -d "$D/pair7" ] || cp -a "$D/pair" "$D/pair7"
for zh in 1 0; do echo "-- battery VS_ZH=$zh $(ts)"
  ( export VS_ZH=$zh; PAIR7_W=$W PAIR7_D=$D PAIR7_INPUTS=$W/bench bash $V/specs/fold-fix/pair7/pair7-battery-linux.sh 2>&1 | grep -E 'CONSUMER|VERDICT|CONSUMERS' )
  mkdir -p $D/battery-zh$zh; cp -a $D/logs/consumer-* $D/battery-zh$zh/ 2>/dev/null
done
echo "CHECKS-DONE $(ts)"
