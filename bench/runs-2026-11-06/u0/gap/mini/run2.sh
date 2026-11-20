#!/bin/bash
# compile-only bisection of window->strings's body inlined into a def (no run: dst is a reserved, unfilled window)
M=$(cd "$(dirname "$0")" && pwd); V=/home/user/wt-1brc/vs
for f in $M/n*.vs; do q=$(basename $f .vs)
  ( cd $V && timeout 120 bash scripts/vs-wasm-leg --cli compile $f -o $M/$q.wasm ) > $M/$q.compile.log 2>&1; rc=$?
  echo "$q rc=$rc gap: $(grep -E '^(V [0-9]+ 0 |G |X )' $M/$q.compile.log | tr '\n' ';')"
done
