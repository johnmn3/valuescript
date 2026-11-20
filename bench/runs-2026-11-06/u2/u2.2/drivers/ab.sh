#!/bin/bash
# U2.2 COPY (L-TOOL, DRV row, PLAN SS8.3 TOOL-5): repointed from u2.1/drivers -- S= is durable ~/workspace scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session scratchpad and home paths are gone. Bodies are U2.1's, unchanged.
# same-box A/B: vanilla_1brc compiled and run by Unit 1's pair (3261508d, from git at 1bffceb9a) and by U2.1's (61a516ab,
# installed), alternating, 500k / 1w, two runs each; the rows as u1/measure.sh's ser rows.
set -u -o pipefail
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}; V=$R/vs; U2=$V/bench/runs-2026-11-06/u2
O=$U2/u2.2/runs/ab; mkdir -p $O; DATA=$S/data; T=$U2/tools
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH
( cd $V && timeout 600 bash scripts/vs-wasm-leg --cli compile bench/1brc/vanilla_1brc.vs -o $O/new.wasm ) > $O/new.compile.log 2>&1
( cd $V && VALUESCRIPT_PATH=$S/u2.2/oldpair/valuescript.wasm VALUESCRIPT_CORE_PATH=$S/u2.2/oldpair/valuescript-core.wasm timeout 600 bash scripts/vs-wasm-leg --cli compile bench/1brc/vanilla_1brc.vs -o $O/old.wasm ) > $O/old.compile.log 2>&1
echo "$(ts) ET AB compiled new $(wc -c < $O/new.wasm) old $(wc -c < $O/old.wasm) · load $(cut -d' ' -f1-3 /proc/loadavg)" | tee -a $O/ab.log
for i in 1 2; do for side in old new; do
  ( cd $O && timeout 900 python3 -I $T/rss.py "${WT[@]}" --dir $DATA::/ $side.wasm /v500k.txt 250000 phases ) > $O/$side-$i.out 2> $O/$side-$i.err
  echo "$(ts) ET AB $side run$i $(tail -1 $O/$side-$i.err) check=$(python3 -I $T/check2.py $O/$side-$i.out $DATA/ref-v500k.txt 2>&1 | tail -1) | $(grep -E '^MAIN' $O/$side-$i.out | cut -c1-120)" | tee -a $O/ab.log
done; done
