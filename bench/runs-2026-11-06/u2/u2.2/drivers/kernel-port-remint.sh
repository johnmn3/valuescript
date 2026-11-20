#!/bin/bash
# kernel-port-remint.sh — mint ONE kernel port's records WITHOUT a whole-file
# session (the READERDEFECT route, 2026-11-07; reusable by L-PORTPASS for
# program_runtime.vs, whose (def module-form …) is missing its closing paren
# and therefore cannot be session-loaded/minted at all — see
# u2.2-plan/lanes/READERDEFECT-REPORT.md).
#
# This is the tree's own kernel fold (precedent: docs/port-gap-closure/
# coordination/data/model-migration/act0-a/renc-a.sh), scoped to one port:
#   1. compile toolchain/kernel-encode.vs over the tree's shipped pair
#      (the pair is the records' minter);
#   2. toolchain/kernel-census k1 (wat-port plan spans -> per-chunk
#      kernel-encode processes; NEVER reads the port whole);
#   3. toolchain/kernel-encode-parity vs the port gate's K1 emit
#      (scripts/dsl-port-gate output .wasm) — bodies must byte-match;
#   4. toolchain/kernel-records -> replace records/<ns> whole;
#   5. records.py check must read stale 0 · doubled 0.
# A FULL census is required, not only changed defns: bodies are written in
# the port's whole index space, so any inserted defn shifts later indices.
#
# usage: kernel-port-remint.sh <worktree-vs-dir> <port-file> <ns> <gate-emit.wasm> [chunk]
#   e.g. kernel-port-remint.sh ~/workspace/wt/X/vs src/vs/kernel/wasm/program_runtime.vs \
#          vs.kernel.wasm.program-runtime .work/gate/program-runtime/dsl.wasm 256
# Work products land in <vs>/.work/remint-<port>/ (never /tmp). Run detached;
# census is the long leg (program_runtime: 615 s quiet-box receipt at
# chunk 16 in renc; 2,597 s at chunk 256 under load ~12-15 on 2026-11-07).
set -euo pipefail
VS=$1; PORT=$2; NS=$3; EMIT=$4; CHUNK=${5:-256}
P=$(basename "$PORT" .vs)
W=$VS/.work/remint-$P; mkdir -p "$W/census"
cd "$VS"
export PATH=$VS/../../node_modules/.bin:/home/hatch/.local/bin:$PATH
MINTER=$(sha256sum < src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
echo "remint: port $PORT ns $NS minter $MINTER chunk $CHUNK"
[ -s "$W/kernel-encode.wasm" ] || bin/vs compile toolchain/kernel-encode.vs -o "$W/kernel-encode.wasm"
# pre-seed the census wat-port driver if a gate compile is at hand (optional):
#   cp <gate-dir>/wat-port.wasm "$W/census/wat-port.wasm"
KERNEL_CENSUS_CHUNK=$CHUNK bash toolchain/kernel-census "$PORT" k1 "$W/kernel-encode.wasm" "$W/census" | tee "$W/census.log"
grep -q "refused 0 · failed 0" "$W/census.log"
python3 -I toolchain/kernel-encode-parity "$EMIT" "$W/census/encode.out" | tee "$W/parity.log"
grep -q "0 differ" "$W/parity.log"
python3 -I toolchain/kernel-records "$PORT" "$NS" "$W/census" "$W/census/encode.out" "$MINTER" "$W/out" | tee "$W/records.log"
rm -rf "records/$NS"; cp -r "$W/out/$NS" "records/$NS"
python3 -I toolchain/records.py check records | tee "$W/check.log"
grep -q "stale 0 · doubled 0" "$W/check.log"
echo "REMINT-OK $NS"
