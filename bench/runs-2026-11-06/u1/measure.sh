#!/bin/bash
# c-speed Unit 1 done-bar measurer (PLAN.md §3 Unit 1 "Done-bar (measured)" items 1-6; u1/CHANGES.md §2 step 3): u0's recipe
# (u0/run.sh) with in-repo paths. Tooling, bash.
#   measure.sh <data-dir> <bin-dir> <part>...      parts: build why v1k v500k m5 mmap static scaling summ
# <data-dir> holds v1k.txt v500k.txt m5.txt and cfast's ref-{v1k,v500k,m5}.txt (made by `node bench/1brc/generate.js
# --rows N --output …` and `cfast <file> --workers 1`; the sha256 of each is written to runs/data.sha256 on the first part).
# <bin-dir> (outside the repo) takes the compiled programs. Every run: `timeout 900 python3 -I u2/tools/rss.py …`
# (rc, wall_ms, maxrss_kb on stderr), output classified by u2/tools/check2.py against cfast's (IDENTICAL required), NUL
# bytes counted, the pair id on every header line. Resumable: a run whose .err already holds wall_ms is skipped.
# Logs: runs/<name>-<i>.{out,err}; one line per run in runs/rows.log; compiles in runs/build/.
set -u -o pipefail
U=$(cd "$(dirname "$0")" && pwd); V=$(cd $U/../../.. && pwd); R=$(cd $V/.. && pwd)
DATA=$(cd "$1" && pwd); B=$(mkdir -p "$2" && cd "$2" && pwd); shift 2
O=$U/runs; L=$O/build; mkdir -p $O $L
T=$V/bench/runs-2026-11-06/u2/tools; U0=$V/bench/runs-2026-11-06/u0
export PATH=$R/node_modules/.bin:$PATH
MESH=$V/term/hosts/wasmtime/vs-mesh
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
pair(){ sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16; }
hdr(){ echo "$(ts) ET PART $1 pair $(pair) load $(cut -d' ' -f1-3 /proc/loadavg) $(nproc) cpu" | tee -a $O/rows.log; }
[ -s $O/data.sha256 ] || (cd $DATA && sha256sum v1k.txt v500k.txt m5.txt ref-v1k.txt ref-v500k.txt ref-m5.txt) > $O/data.sha256
# row <name> <reps> <set: v1k|v500k|m5|collide> <workdir> <cmd...>   (@D@ in cmd = the data file)
row(){
  local name=$1 reps=$2 set=$3 wd=$4; shift 4
  local d ref i
  if [ $set = collide ]; then d=$U0/collide.txt; ref=$U0/collide.expected.txt; else d=$DATA/$set.txt; ref=$DATA/ref-$set.txt; fi
  for i in $(seq 1 $reps); do
    grep -q wall_ms $O/$name-$i.err 2>/dev/null && continue
    ( cd $wd && timeout 900 python3 -I $T/rss.py "${@//@D@/$d}" ) > $O/$name-$i.out 2> $O/$name-$i.err
    local chk; chk=$(python3 -I $T/check2.py $O/$name-$i.out $ref 2>&1 | tail -1)
    echo "$(ts) ROW $name run$i $(tail -1 $O/$name-$i.err) check=$chk nul=$(tr -cd '\000' < $O/$name-$i.out | wc -c) $(sed -n 2p $O/$name-$i.out | cut -c1-40) | $(tail -n +3 $O/$name-$i.out | grep -E '^(MAIN|TABLE|ARM1)' | tr '\n' ' ')" | tee -a $O/rows.log
  done; }
# serial vanilla-shaped program: the wasmtime CLI, the data dir preopened as /
ser(){ local name=$1 bin=$2 set=$3 reps=$4; shift 4
  row $name $reps $set $B "${WT[@]}" "$@" --dir $DATA::/ $bin.wasm /$set.txt 250000 phases; }
mesh4(){ row $1 $4 $3 $B env -i PATH=$PATH HOME=$HOME python3 $MESH $2.threads.wasm --workers 4 -- @D@ 250000 phases; }
mmaprow(){ row $1-${3}w-$2 $4 $2 $B env -i PATH=$PATH HOME=$HOME VS_MESH_MMAP=1 python3 $MESH $1.threads.wasm --workers $3 -- @D@ $3 8388608 phases; }
# compile <name> <src> [env assignments…]: the program on the installed pair, logged with its wall, size and gap rows
compile(){ local n=$1 src=$2; shift 2; local t0=$EPOCHREALTIME
  ( cd $V && env "$@" timeout 600 bash scripts/vs-wasm-leg --cli compile $src -o $B/$n.wasm ) > $L/$n.compile.log 2>&1; local rc=$?
  echo "$(ts) COMPILE $n src=$src env=[$*] rc=$rc ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) size=$(wc -c < $B/$n.wasm 2>/dev/null) gaps=$(grep -cE '^(V [0-9]+ 0 |G )' $L/$n.compile.log)" | tee -a $O/rows.log; return $rc; }
transform(){ python3 -I $V/wasm-threads/transform.py $B/$1.wasm $B/$1.names $B/$1.threads.wasm > $L/$1.transform.log 2>&1
  echo "$(ts) TRANSFORM $1 rc=$? size=$(wc -c < $B/$1.threads.wasm 2>/dev/null)" | tee -a $O/rows.log; }
F3=(a b c d f h r)

for part in "$@"; do hdr $part; case $part in
build)
  [ -x $B/cfast ] || cc -O3 -march=native -pthread -o $B/cfast $V/bench/1brc/cfast.c
  compile vanilla_1brc bench/1brc/vanilla_1brc.vs && transform vanilla_1brc
  compile vanilla_f1off bench/1brc/vanilla_1brc.vs VS_F1=0
  for x in "${F3[@]}"; do compile vanilla_f3${x}off bench/1brc/vanilla_1brc.vs VS_F3$x=0; done
  compile vanilla_fuseonly_1brc $U0/vanilla_fuseonly_1brc.vs
  compile line_fold_probe bench/runs-2026-11-06/u1/line_fold_probe.vs
  for b in bench_mmap bench_mmap_plain bench_mmap_p; do compile $b bench/1brc/$b.vs && transform $b; done
  # the --debug copies for the static counts (named functions in the wat)
  for p in "vanilla_1brc_dbg bench/1brc/vanilla_1brc.vs" "bench_mmap_dbg bench/1brc/bench_mmap.vs" "line_fold_probe_dbg bench/runs-2026-11-06/u1/line_fold_probe.vs"; do set -- $p
    ( cd $V && timeout 600 bash scripts/vs-wasm-leg --cli compile --debug $2 -o $B/$1.wasm ) > $L/$1.compile.log 2>&1
    echo "$(ts) COMPILE $1 (--debug) rc=$? size=$(wc -c < $B/$1.wasm 2>/dev/null)" | tee -a $O/rows.log
    wasm2wat --enable-all $B/$1.wasm -o $B/$1.wat 2> $L/$1.wasm2wat.log; echo "$(ts) WASM2WAT $1 rc=$? lines=$(wc -l < $B/$1.wat 2>/dev/null)" | tee -a $O/rows.log
  done ;;
why) # done-bar items 2 and 6: VS_RUNG=why at compile, stderr banked (a fresh output name so the compile cache is not consulted)
  for p in "vanilla_1brc bench/1brc/vanilla_1brc.vs" "bench_mmap bench/1brc/bench_mmap.vs" "line_fold_probe bench/runs-2026-11-06/u1/line_fold_probe.vs" "bench_mmap_plain bench/1brc/bench_mmap_plain.vs"; do set -- $p
    ( cd $V && VS_RUNG=why timeout 600 bash scripts/vs-wasm-leg --cli compile $2 -o $B/$1.why.wasm ) > $O/why-$1.log 2>&1
    echo "$(ts) WHY $1 rc=$? lines=$(wc -l < $O/why-$1.log) rung-off=$(grep -c 'RUNG-OFF' $O/why-$1.log) scope-open=$(grep -c 'SCOPE-OPEN' $O/why-$1.log)" | tee -a $O/rows.log
  done ;;
v1k)
  ser vanilla-1w-v1k-warm vanilla_1brc v1k 1
  ser vanilla-1w-v1k vanilla_1brc v1k 3
  mesh4 vanilla-4w-v1k-warm vanilla_1brc v1k 1
  mesh4 vanilla-4w-v1k vanilla_1brc v1k 3
  for v in vanilla_f1off vanilla_fuseonly_1brc line_fold_probe; do ser $v-1w-v1k-warm $v v1k 1; done ;;
v500k) # item 1: VS_F1 on / off; the leave-one-out F3 switches (1 run each); fuseonly (the §0.3 restate rule); the probe
  ser vanilla-1w-v500k vanilla_1brc v500k 3
  ser vanilla_f1off-1w-v500k vanilla_f1off v500k 3
  ser vanilla_fuseonly_1brc-1w-v500k vanilla_fuseonly_1brc v500k 3
  ser line_fold_probe-1w-v500k line_fold_probe v500k 3
  for x in "${F3[@]}"; do ser vanilla_f3${x}off-1w-v500k vanilla_f3${x}off v500k 1; done
  mesh4 vanilla-4w-v500k vanilla_1brc v500k 3 ;;
m5) # 5M: one run first (u0: every vanilla-family 5M run filled the slab); REPS more when it completes
  ser vanilla-1w-m5 vanilla_1brc m5 ${REPS:-1}
  mesh4 vanilla-4w-m5 vanilla_1brc m5 ${REPS:-1}
  ser vanilla_fuseonly_1brc-1w-m5 vanilla_fuseonly_1brc m5 ${REPS:-1}
  ser line_fold_probe-1w-m5 line_fold_probe m5 ${REPS:-1} ;;
mmap) # items 3 and 4: the hand-tuned bench with the compare, PLAIN, and the no-compare control; cfast
  for s in v1k v500k m5; do for n in 1 4; do row cfast-${n}w-$s 3 $s $B $B/cfast @D@ --workers $n; done; done
  for b in bench_mmap bench_mmap_plain bench_mmap_p; do for n in 1 4; do
    row $b-${n}w-v1k-warm 1 v1k $B env -i PATH=$PATH HOME=$HOME VS_MESH_MMAP=1 python3 $MESH $b.threads.wasm --workers $n -- @D@ $n 8388608 phases
    for s in v1k v500k m5; do mmaprow $b $s $n ${MREPS:-3}; done; done; done
  for n in 1 4; do mmaprow bench_mmap collide $n 3; mmaprow bench_mmap_plain collide $n 3; mmaprow bench_mmap_p collide $n 1; done ;;
static) # items 3 and 5: static counts from the --debug wats
  { echo "# $(ts) ET pair $(pair)"
    echo "## bench_mmap scan-rows: calls (item 3: 0 calls of the scope opener leg:r.so)"; python3 -I $U0/scanrows_calls.py $B/bench_mmap_dbg.wat scan-rows
    echo "## vanilla: num-* calls in the fold frames and add-row (item 5)"; python3 -I $U0/scanrows_calls.py $B/vanilla_1brc_dbg.wat fold-chunk add-row line-fold parse-line parse-tenths
    echo "## line_fold_probe: the generated line-fold defn"; python3 -I $U0/scanrows_calls.py $B/line_fold_probe_dbg.wat line-fold fold-text
  } > $O/static.txt 2>&1; echo "$(ts) STATIC rc=$? -> runs/static.txt" | tee -a $O/rows.log ;;
scaling)
  ( cd $V && timeout 900 bash scripts/check-scaling --runs 3 ) > $O/scaling.log 2>&1; echo "$(ts) SCALING rc=$? $(grep SCALING: $O/scaling.log | tail -1)" | tee -a $O/rows.log ;;
summ) python3 -I $U/summ.py; echo "$(ts) SUMM -> runs/summary.txt runs/marginal.txt" | tee -a $O/rows.log ;;
esac; done
echo "$(ts) DONE $*" | tee -a $O/rows.log
