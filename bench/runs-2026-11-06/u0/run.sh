#!/bin/bash
# Unit 0 measurer (cspeed/PLAN.md §3 Unit 0 items 5-6 and the done-bar table). Tooling, bash. Usage: run.sh <part>...
# The recipe (fastpath/run.sh): each run under `timeout 900 python3 -I rss.py` (wall_ms, maxrss_kb), output classified by
# fastpath/check2.py against cfast's (IDENTICAL required), NUL bytes counted, the pair id on every header line.
# Resumable: a run whose .err already holds wall_ms is skipped. Logs: runs/<name>-<i>.{out,err}; one line per run in
# runs/rows.log. Binaries from build.sh in /home/user/b1work/u0m/.
set -u -o pipefail
R=/home/user/wt-1brc; V=$R/vs; W=/home/user/b1work; F=$W/fastpath; B=$W/u0m; U=$V/bench/runs-2026-11-06/u0
O=$U/runs; mkdir -p $O; DATA=$W/data
MESH=$V/term/hosts/wasmtime/vs-mesh
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y)
STK=(-W max-wasm-stack=67108864)
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
pair(){ sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16; }
hdr(){ echo "$(ts) ET PART $1 pair $(pair) load $(cut -d' ' -f1-3 /proc/loadavg) $(nproc) cpu" | tee -a $O/rows.log; }
# row <name> <reps> <set: v1k|v500k|m5|collide> <workdir> <cmd...>
row(){
  local name=$1 reps=$2 set=$3 wd=$4; shift 4
  local d ref i
  if [ $set = collide ]; then d=$U/collide.txt; ref=$U/collide.expected.txt; else d=$DATA/$set.txt; ref=$F/ref-$set.txt; fi
  for i in $(seq 1 $reps); do
    grep -q wall_ms $O/$name-$i.err 2>/dev/null && continue
    ( cd $wd && timeout 900 python3 -I $W/rss.py "${@//@D@/$d}" ) > $O/$name-$i.out 2> $O/$name-$i.err
    local chk; chk=$(python3 -I $F/check2.py $O/$name-$i.out $ref $d 2>&1 | tail -1)
    echo "$(ts) ROW $name run$i $(tail -1 $O/$name-$i.err) check=$chk nul=$(tr -cd '\000' < $O/$name-$i.out | wc -c) $(sed -n 2p $O/$name-$i.out | cut -c1-40) | $(tail -n +3 $O/$name-$i.out | grep -E '^(MAIN|TABLE)' | tr '\n' ' ')" | tee -a $O/rows.log
  done; }
cfastrow(){ local set=$1; for n in 1 4; do row cfast-${n}w-$set 3 $set $W $B/cfast @D@ --workers $n; done; }
mmaprow(){ # bin set n reps
  row $1-${3}w-$2 $4 $2 $B env -i PATH=$PATH HOME=$HOME VS_MESH_MMAP=1 python3 $MESH $1.threads.wasm --workers $3 -- @D@ $3 8388608 phases; }
streamrow(){ row $1-${3}w-$2 $4 $2 $B env -i PATH=$PATH HOME=$HOME python3 $MESH $1.threads.wasm --workers $3 -- @D@ $3 8388608 phases; }
# serial vanilla-shaped program: wasmtime CLI, the data dir preopened as /
ser(){ # name bin set reps [extra wasmtime flags...]
  local name=$1 bin=$2 set=$3 reps=$4; shift 4
  row $name $reps $set $B "${WT[@]}" "$@" --dir $DATA::/ $bin.wasm /$set.txt 250000 phases; }
mesh4(){ # name bin set reps
  row $1 $4 $3 $B env -i PATH=$PATH HOME=$HOME python3 $MESH $2.threads.wasm --workers 4 -- @D@ 250000 phases; }
VARS="vanilla_fuseonly_1brc vanilla_fused_1brc vanilla_rung_1brc vanilla_inplace_1brc vanilla_f5_1brc_loop vanilla_f5_1brc_reduce"

for part in "$@"; do hdr $part; case $part in
quick)
  [ -x $B/cfast ] || cc -O3 -march=native -pthread -o $B/cfast $V/bench/1brc/cfast.c
  for s in v1k v500k m5; do cfastrow $s; done
  for b in bench_mmap bench_mmap_p; do for n in 1 4; do
    row $b-${n}w-v1k-warm 1 v1k $B env -i PATH=$PATH HOME=$HOME VS_MESH_MMAP=1 python3 $MESH $b.threads.wasm --workers $n -- @D@ $n 8388608 phases
    for s in v1k v500k m5; do mmaprow $b $s $n 3; done; done; done
  for n in 1 4; do for s in v1k v500k m5; do streamrow bench_stream $s $n 3; done; done
  for n in 1 4; do mmaprow bench_mmap collide $n 3; mmaprow bench_mmap_p collide $n 1; streamrow bench_stream collide $n 3; done
  ;;
door)
  for i in 1 2 3; do
    grep -q wall_ms $O/door-$i.err 2>/dev/null && continue
    ( cd $B && timeout 900 python3 -I $W/rss.py "${WT[@]}" "${STK[@]}" door_bench.wasm ) > $O/door-$i.out 2> $O/door-$i.err
    echo "$(ts) ROW door run$i $(tail -1 $O/door-$i.err)" | tee -a $O/rows.log; done ;;
v1k)
  ser vanilla-1w-v1k-warm vanilla_1brc v1k 1 "${STK[@]}"
  ser vanilla-1w-v1k vanilla_1brc v1k 3 "${STK[@]}"
  mesh4 vanilla-4w-v1k-warm vanilla_1brc v1k 1
  mesh4 vanilla-4w-v1k vanilla_1brc v1k 3
  for v in $VARS; do ser $v-1w-v1k-warm $v v1k 1 "${STK[@]}"; done ;;
ab) # item 5: max-wasm-stack A/B, interleaved, vanilla 500k serial, defaults; the "stk" arm is also the vanilla 500k/1w row
  for i in 1 2 3; do
    row vanilla-1w-v500k-stk-r$i 1 v500k $B "${WT[@]}" "${STK[@]}" --dir $DATA::/ vanilla_1brc.wasm /v500k.txt 250000 phases
    row vanilla-1w-v500k-nostk-r$i 1 v500k $B "${WT[@]}" --dir $DATA::/ vanilla_1brc.wasm /v500k.txt 250000 phases
  done
  ser vanilla-1w-v500k-best vanilla_1brc v500k 3 "${STK[@]}" -C inlining=y --env VS_TALLY_FLUSH=batched --env VS_EEK=skip-when-ks-off ;;
v500k)
  mesh4 vanilla-4w-v500k vanilla_1brc v500k 3
  for v in $VARS; do ser $v-1w-v500k $v v500k 3 "${STK[@]}"; done ;;
m5probe)
  ser vanilla-1w-m5 vanilla_1brc m5 1 "${STK[@]}" ;;
m5vanilla) # $REPS (default 3)
  ser vanilla-1w-m5 vanilla_1brc m5 ${REPS:-3} "${STK[@]}"
  mesh4 vanilla-4w-m5 vanilla_1brc m5 ${REPS:-3} ;;
m5vars)
  for v in ${ONLY:-$VARS}; do ser $v-1w-m5 $v m5 ${REPS:-3} "${STK[@]}"; done ;;
esac; done
echo "$(ts) DONE $*" | tee -a $O/rows.log
