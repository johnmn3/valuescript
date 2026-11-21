#!/bin/bash
# THE 4-WORKER REPRODUCER (2026-11-21): plE.vs is vanilla 1BRC with add-row's count written (+ (nth s 3) 1), which
# the ROW fold refuses, so the stats site runs the fused LINE fold (fold-chunk__line-fold1) over LineRange chunks on
# the mesh's workers. 1 worker: always right. 4 workers: mostly wrong. plE catches the fold's exception and prints it
# whole (the embedder's RUN-TRIP line cuts it at 178 bytes). Usage: run.sh <v500k.txt> [workers] [runs]
d=$(cd "$(dirname "$0")" && pwd); f=${1:?the measurements file}; w=${2:-4}; n=${3:-4}
for i in $(seq 1 "$n"); do
  VS_MESH_FOLD=0 timeout 900 vs mesh "$d/plE.vs" --workers "$w" -- "$f" 50000 phases > /tmp/w4bug.$i.out 2>&1
  echo "run $i: $(grep -ao 'fold-ms [0-9]*' /tmp/w4bug.$i.out) $(grep -a '^MSG' /tmp/w4bug.$i.out | cut -c1-100) $(grep -ao 'stations=[0-9]*' /tmp/w4bug.$i.out)"
done
