#!/usr/bin/env bash
# Lane P2: the Phase-4 cold-start PAIR. One fixed image, two boot
# arms of the same route2 "cohost" role, interleaved round by round:
#   SNAP=1  boot-from-snapshot! (the recorded boot, replayed)
#   SNAP=0  boot! from sources (scratch)
# Every run is a fresh Node process and a fresh region dir (cold).
# The role itself prints COHOST-BOOT-MS; the driver also records
# the runner wall per run. Usage: run-pair.sh [rounds]
set -uo pipefail
ROUNDS="${1:-4}"
IMG="$HOME/lane-p2/stage-snap2/out-body/classes.wasm"
PIN="$HOME/lane-p2/stage-snap2/pin-manifest.json"
SNAPRUN="$HOME/lane-p2/repo/multi-bodied/teavm/jobs/p4-lazy/snaprun.mjs"
export ROUTE2_DIR="$HOME/lane-p2/repo/multi-bodied/route2-teavm"
export PIN_MANIFEST="$PIN"
cp "$HOME/lane-p2/stage-snap2/out-body/manifest.json" "$PIN"
OUT="$HOME/lane-p2/pair"; mkdir -p "$OUT"
echo "PAIR image=$IMG rounds=$ROUNDS"
echo "image-sha256=$(sha256sum "$IMG" | cut -d' ' -f1)"
n=0
for r in $(seq 1 "$ROUNDS"); do
  for arm in snap scratch; do
    n=$((n+1))
    if [ "$arm" = snap ]; then S=1; else S=0; fi
    W="$OUT/run-$n-$arm"; mkdir -p "$W"
    start=$(date +%s%3N)
    SNAP=$S COHOST_TIMEOUT_MS=1200000 timeout 1500 \
      node --experimental-wasm-exnref "$SNAPRUN" "$IMG" "$W/snapdir" \
      > "$W.log" 2>&1
    rc=$?
    end=$(date +%s%3N)
    bootms=$(grep -o 'COHOST-BOOT-MS= [0-9]*' "$W.log" | head -1 | grep -o '[0-9]*$')
    echo "RUN $n ARM $arm rc=$rc WALL-MS $((end-start)) COHOST-BOOT-MS ${bootms:-NONE} log=$W.log"
  done
done
echo "PAIR DONE"
