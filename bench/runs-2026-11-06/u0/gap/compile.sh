#!/bin/bash
# Unit 0 item 2: compile the gap probes one at a time on the tree's pair; one log per probe in this directory.
# usage: compile.sh [probe…]   (default: p0_control p1_redef p2_nosort p3_zeroarg)
set -u -o pipefail
G=$(cd "$(dirname "$0")" && pwd); V=/home/user/wt-1brc/vs
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S ET'; }
echo "$(ts) pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) load $(cut -d' ' -f1-3 /proc/loadavg)"
for p in "${@:-p0_control p1_redef p2_nosort p3_zeroarg}"; do for q in $p; do
  t0=$(date +%s%N)
  ( cd $V && timeout 300 bash scripts/vs-wasm-leg --cli compile $G/$q.vs -o $G/$q.wasm ) > $G/$q.compile.log 2>&1; rc=$?
  echo "$(ts) $q rc=$rc $(( ($(date +%s%N)-t0)/1000000 )) ms; gap rows: $(grep -E '^(V [0-9]+ 0 |G |X )' $G/$q.compile.log | tr '\n' ';')"
done; done
