#!/bin/bash
# Unit 0 item 3 (W2): compile each variant, thread-transform it, run it on v1k.txt at 1 worker (wasmtime run) and at 4
# workers (vs-mesh), and classify each output against cfast's with check2.py. Tooling, bash. Usage: w2_check.sh [name…]
# Artifacts: /home/user/b1work/u0w2/ (outside the repo); logs: this directory's w2-logs/.
set -u -o pipefail
R=/home/user/wt-1brc; V=$R/vs; W=/home/user/b1work; F=$W/fastpath; B=$W/u0w2
U=$V/bench/runs-2026-11-06/u0; L=$U/w2-logs; mkdir -p $B $L
D=$W/data/v1k.txt; REF=$F/ref-v1k.txt
[ -s $REF ] || $W/cfast $D --workers 1 > $REF
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
MESH=$V/term/hosts/wasmtime/vs-mesh
ts(){ TZ=America/New_York date '+%H:%M:%S'; }
names=("$@"); [ ${#names[@]} -gt 0 ] || names=(vanilla_fuseonly_1brc vanilla_fused_1brc vanilla_rung_1brc vanilla_inplace_1brc vanilla_f5_1brc_loop vanilla_f5_1brc_reduce)
echo "$(ts) ET pair $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) data $D rows $(wc -l < $D) ref $REF"
for n in "${names[@]}"; do
  src=$U/$n.vs; [ -f $src ] || src=$V/bench/1brc/$n.vs
  t0=$EPOCHREALTIME
  ( cd $V && timeout 300 bash scripts/vs-wasm-leg --cli compile $src -o $B/$n.wasm ) > $L/$n.compile.log 2>&1; rc=$?
  echo "$(ts) COMPILE $n rc=$rc ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) size=$(wc -c < $B/$n.wasm 2>/dev/null)"
  [ $rc = 0 ] || { tail -5 $L/$n.compile.log; continue; }
  ( cd $B && timeout 60 "${WT[@]}" --dir $W/data::/ $n.wasm /v1k.txt 250000 phases ) > $L/$n.1w.out 2> $L/$n.1w.err; rc=$?
  echo "$(ts) RUN $n 1w rc=$rc check=$(python3 -I $F/check2.py $L/$n.1w.out $REF $D 2>&1 | tail -1) $(grep -o 'MAIN.*' $L/$n.1w.out)"
  python3 $V/wasm-threads/transform.py $B/$n.wasm $B/$n.names $B/$n.threads.wasm > $L/$n.transform.log 2>&1; rc=$?
  [ $rc = 0 ] || { echo "$(ts) TRANSFORM $n rc=$rc"; tail -3 $L/$n.transform.log; continue; }
  # 4 workers: chunk-lines 250 so the 1,000 rows make 4 chunks and pmap really dispatches
  ( cd $B && timeout 120 python3 $MESH $n.threads.wasm --workers 4 -- $D 250 phases ) > $L/$n.4w.out 2> $L/$n.4w.err; rc=$?
  echo "$(ts) RUN $n 4w(250-line chunks) rc=$rc check=$(python3 -I $F/check2.py $L/$n.4w.out $REF $D 2>&1 | tail -1) $(grep -o 'MAIN.*' $L/$n.4w.out)"
done
echo "$(ts) W2-DONE"
