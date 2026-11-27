#!/bin/bash
# build.sh <tag> <prog.vs> [vs-tree] — compile (env passes through, e.g. VS_F6=0) + transform + precompile
set -u; R=/workspace/jobs/vol/1brc; B=${3:-$R/w13/tree/vs}
export PAIR7_BENCH=$R/wpar/bench VL_COMPILE_CAP=900
bash $R/valuescript/specs/fold-fix/pair7/pair7-ladder.sh build "$1" "$B" "$2"
echo "ROW-ARM $1: $(grep -c '__row-run' $PAIR7_BENCH/bin/$1.names 2>/dev/null) __row-run names; fold-site refs: $(grep -c 'prog-h-fold-site' $PAIR7_BENCH/bin/$1.names 2>/dev/null)"
