#!/bin/bash
# same-box A/B: vanilla_1brc compiled and run by Unit 1's pair (3261508d, from git at 1bffceb9a) and by U2.1's (61a516ab,
# installed), alternating, 500k / 1w, two runs each; the rows as u1/measure.sh's ser rows.
set -u -o pipefail
S=/tmp/claude-0/-home-user/2b6d9dec-31e8-56ec-aff2-43aa014210c0/scratchpad; V=/home/user/atom.broker/vs; U2=$V/bench/runs-2026-11-06/u2
O=$U2/u2.1/runs/ab; mkdir -p $O; DATA=$S/data; T=$U2/tools
export PATH=$S/wasmtime-dl/wasmtime-v45.0.1-x86_64-linux:/home/user/atom.broker/node_modules/.bin:$PATH
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH
( cd $V && timeout 600 bash scripts/vs-wasm-leg --cli compile bench/1brc/vanilla_1brc.vs -o $O/new.wasm ) > $O/new.compile.log 2>&1
( cd $V && VALUESCRIPT_PATH=$S/u2.1/oldpair/valuescript.wasm VALUESCRIPT_CORE_PATH=$S/u2.1/oldpair/valuescript-core.wasm timeout 600 bash scripts/vs-wasm-leg --cli compile bench/1brc/vanilla_1brc.vs -o $O/old.wasm ) > $O/old.compile.log 2>&1
echo "$(ts) ET AB compiled new $(wc -c < $O/new.wasm) old $(wc -c < $O/old.wasm) · load $(cut -d' ' -f1-3 /proc/loadavg)" | tee -a $O/ab.log
for i in 1 2; do for side in old new; do
  ( cd $O && timeout 900 python3 -I $T/rss.py "${WT[@]}" --dir $DATA::/ $side.wasm /v500k.txt 250000 phases ) > $O/$side-$i.out 2> $O/$side-$i.err
  echo "$(ts) ET AB $side run$i $(tail -1 $O/$side-$i.err) check=$(python3 -I $T/check2.py $O/$side-$i.out $DATA/ref-v500k.txt 2>&1 | tail -1) | $(grep -E '^MAIN' $O/$side-$i.out | cut -c1-120)" | tee -a $O/ab.log
done; done
