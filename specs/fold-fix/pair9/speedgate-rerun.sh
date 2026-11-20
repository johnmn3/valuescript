#!/bin/bash
# speedgate-rerun.sh — THE SPEED GATE re-run on the SAME landed bytes in a calm window (parent 9:33 PM: the first
# land's 1.04 STOP was at load1 9.5; pair 9 passed 1.01 on identical bytes). new = <D>/link7/land, previous = pair 6K.
set -u; W=${PAIR7_W:-/workspace/jobs/vol/1brc/wvs}; D=${PAIR7_D:-$W/pair9v-delta}; V=$W/tree/vs; H=$(dirname "$0")
bash "$H/calm-gate.sh" ${CALM_WAIT:-2700} pair9v-speedgate; cg=$?
echo "speed gate start: load1=$(cut -d' ' -f1 /proc/loadavg) calm=$([ $cg = 0 ] && echo yes || echo NO) land $(sha256sum < $D/link7/land/valuescript.wasm | cut -c1-16)"
bash "$V/toolchain/speed-gate" "$D/link7/land" "$W/pair6k" "$D/link7" > "$D/logs/speedgate-rerun.log" 2>&1; rc=$?
echo "speed gate end: load1=$(cut -d' ' -f1 /proc/loadavg) rc=$rc $(grep -E '^SPEED-GATE: ' "$D/logs/speedgate-rerun.log" | tail -1)"
