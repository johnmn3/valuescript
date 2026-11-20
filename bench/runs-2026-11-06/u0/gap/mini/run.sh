#!/bin/bash
# compile each mini probe; rc and gap rows per probe, logs beside them
M=$(cd "$(dirname "$0")" && pwd); V=/home/user/wt-1brc/vs
for f in $M/m*.vs; do q=$(basename $f .vs)
  ( cd $V && timeout 120 bash scripts/vs-wasm-leg --cli compile $f -o $M/$q.wasm ) > $M/$q.compile.log 2>&1; rc=$?
  out=""; [ $rc = 0 ] && out=$(cd $M && timeout 60 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 $q.wasm 2>&1 | head -3 | tr '\n' ' ')
  echo "$q rc=$rc gap: $(grep -E '^(V [0-9]+ 0 |G |X )' $M/$q.compile.log | tr '\n' ';') out: $out"
done
