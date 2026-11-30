#!/bin/bash
# run.sh <tag> <data> <workers> [vs-tree] — one timed run behind the calm gate
set -u; R=/workspace/jobs/vol/1brc; B=${4:-$R/w13/tree/vs}
export PAIR7_BENCH=$R/wpar/bench VL_RUN_CAP=${VL_RUN_CAP:-600}
$R/wpar/cg.sh ${CG_WAIT:-1800} | tail -1 | tee /dev/stderr | grep -q "^CALM" || { echo "SKIP $1 $2 $3w: box not calm (no timing taken)"; exit 4; }
bash $R/valuescript/specs/fold-fix/pair7/pair7-ladder.sh run "$1" "$B" "$R/wpar/bench/$2.txt" "$3" 250000 phases
