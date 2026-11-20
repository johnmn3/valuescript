#!/bin/bash
# U2.2 COPY (L-TOOL, DRV row, PLAN SS8.3 TOOL-5): repointed from u2.1/drivers -- S= is durable ~/workspace scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session scratchpad and home paths are gone. Bodies are U2.1's, unchanged.
# c-speed U2.1, THE DONE BAR (U2.1-CHANGES.md §3) on the INSTALLED pair, one run each unless marked: the xf tables
# (xf_bench2, xf_bench3, xf_bench — the programs pair.sh compiled with the landed pair, which install.sh made the installed
# one: the sha is checked), K8's reproducers (u2/k8/fnval_lap.vs, fnval_nested_lap.vs at 10^6, compiled here), and the
# vanilla 1BRC at 500k / 1w (3 runs) and 5M / 1w (1 run) as u1/measure.sh's `ser` rows (same flags, same checker).
# Logs: vs/bench/runs-2026-11-06/u2/u2.2/runs/ (rows.log one line per run).
set -u -o pipefail
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}; V=$R/vs; U2=$V/bench/runs-2026-11-06/u2; O=$U2/u2.2/runs; B=$S/u2.2/bin; DATA=$S/data
W=$S/u2.2/pairwork; T=$U2/tools
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
mkdir -p $O $B
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
pair(){ sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16; }
log(){ echo "$(ts) ET $*" | tee -a $O/rows.log; }
( cd $DATA && sha256sum -c --quiet $U2/data/data.sha256 ) || { log "STOP: $DATA does not match u2/data/data.sha256"; exit 1; }
[ "$(pair)" = "$(sha256sum < $W/linkwork/land/valuescript.wasm | cut -c1-16)" ] || { log "STOP: the installed pair is not the landed one"; exit 1; }
log "BEGIN U2.1 done bar · pair $(pair) · load $(cut -d' ' -f1-3 /proc/loadavg) · $(nproc) cpu"
compile(){ local n=$1 src=$2; local t0=$EPOCHREALTIME
  ( cd $V && timeout 600 bash scripts/vs-wasm-leg --cli compile $src -o $B/$n.wasm ) > $O/$n.compile.log 2>&1; local rc=$?
  log "COMPILE $n rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) size=$(wc -c < $B/$n.wasm 2>/dev/null)"; }
# a program with no data: rc, wall, maxrss; ROW lines kept in its .out
prog(){ local n=$1 wasm=$2
  timeout 1800 python3 -I $T/rss.py "${WT[@]}" $wasm > $O/$n.out 2> $O/$n.err
  log "RUN $n $(tail -1 $O/$n.err) rows=$(grep -c '^ROW' $O/$n.out) done=$(grep -c '^DONE' $O/$n.out)"; }
# a vanilla-shaped 1BRC run: the data dir preopened as /, output checked against cfast's
ser(){ local name=$1 bin=$2 set=$3 reps=$4 i
  for i in $(seq 1 $reps); do
    ( cd $B && timeout 900 python3 -I $T/rss.py "${WT[@]}" --dir $DATA::/ $bin.wasm /$set.txt 250000 phases ) > $O/$name-$i.out 2> $O/$name-$i.err
    log "ROW $name run$i $(tail -1 $O/$name-$i.err) check=$(python3 -I $T/check2.py $O/$name-$i.out $DATA/ref-$set.txt 2>&1 | tail -1) nul=$(tr -cd '\000' < $O/$name-$i.out | wc -c) | $(tail -n +3 $O/$name-$i.out | grep -E '^(MAIN|TABLE|ARM1)' | tr '\n' ' ' | cut -c1-200)"
  done; }
for n in xf_bench2 xf_bench3 xf_bench; do prog $n $W/$n.wasm; done
compile fnval_lap bench/runs-2026-11-06/u2/k8/fnval_lap.vs && prog fnval_lap $B/fnval_lap.wasm
compile fnval_nested_lap bench/runs-2026-11-06/u2/k8/fnval_nested_lap.vs && prog fnval_nested_lap $B/fnval_nested_lap.wasm
compile vanilla_1brc bench/1brc/vanilla_1brc.vs
ser vanilla-1w-v500k vanilla_1brc v500k 3
ser vanilla-1w-m5 vanilla_1brc m5 1
log "static: prog-h-rf-n $(grep -c 'prog-h-rf-n' $V/src/vs/core.vs) · deleted names $(for x in prog-h-xf-transduce prog-h-rf-reduce prog-h-hof-xfrun prog-h-hof-xfitems prog-h-hof-xflazy vs-isReduced vs-map-lazy vs-filter-lazy map-transducer filter-transducer take-transducer drop-transducer make-async-iterator print-lazy print-seq-items; do echo -n "$x=$(grep -c -- "$x" $V/src/vs/core.vs) "; done)"
log "DONE U2.1 done bar"
