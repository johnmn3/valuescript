#!/usr/bin/env bash
# Pair 13 >4 GB regression (Linux box): the PLAIN idiomatic vanilla_stream.vs (922d1f63a: slurp, split-lines,
# (reduce merge-stats {} (map fold-chunk (partition-all chunk-lines lines)))) compiled with pair 13, over
#   1. a sparse 2^32+123456789-byte file: wasi/file-size AND file-range-size equal stat (64-bit end to end), and
#   2. a dense >=4.3 GB 1BRC file: MAIN rows = every row, hash = cfast's,
# by specs/fold-fix/mac/check-file-size64.sh pointed at pair 13; then this checks the build ARMED (vans.names carries
# __row-run: the deferred-slurp ROW path, so the text is never materialized) and re-runs 4w under /usr/bin/time for
# the peak RSS (a materialized 4.4 GB text cannot fit a wasm32 guest; the RSS shows what the run held).
set -euo pipefail
ROOT=${ROOT:-$(cd "$(dirname "$0")/../../.." && pwd)}
export VS_PAIR_DIR=${VS_PAIR_DIR:-$ROOT/specs/fold-fix/pair13/pair}
export WORK=${WORK:-/workspace/jobs/vol/1brc/size64-p13}
export KEEP_DENSE=1
say() { printf '%s %s\n' "$(date '+%I:%M:%S %p ET')" "$*"; }
out=$(bash "$ROOT/specs/fold-fix/mac/check-file-size64.sh" 2>&1) || { echo "$out"; rm -f "$WORK/bench/v4g.txt"; say "PAIR13-4G FAIL (check-file-size64)"; exit 1; }
echo "$out"
echo "$out" | grep -q 'PASS file-range-size=' || { rm -f "$WORK/bench/v4g.txt"; say "PAIR13-4G FAIL file-range-size not 64-bit"; exit 1; }
grep -q '__row-run' "$WORK/bench/vans.names" || { rm -f "$WORK/bench/v4g.txt"; say "PAIR13-4G FAIL vans.names lacks __row-run (ROW did not arm)"; exit 1; }
say "vans.names carries __row-run: ROW armed"
( cd "$WORK/vs" && /usr/bin/time -v timeout 600 python3 "$ROOT/term/hosts/wasmtime/vs-mesh" \
    "$WORK/bench/vans.threads.wasm" --workers 4 -- "$WORK/bench/v4g.txt" 250000 phases ) \
  > "$WORK/runs/vans-4g-4w.out" 2>"$WORK/runs/vans-4g-4w.err" || { tail -20 "$WORK/runs/vans-4g-4w.err"; rm -f "$WORK/bench/v4g.txt"; say "PAIR13-4G FAIL 4w run"; exit 1; }
h4=$(grep -aE '^\{|^stations=' "$WORK/runs/vans-4g-4w.out" | sha256sum | awk '{print substr($1,1,16)}')
h1=$(grep -aE '^\{|^stations=' "$WORK/runs/vans-4g.out" | sha256sum | awk '{print substr($1,1,16)}')
rss=$(sed -n 's/.*Maximum resident set size (kbytes): //p' "$WORK/runs/vans-4g-4w.err")
el=$(sed -n 's/.*Elapsed (wall clock) time.*: //p' "$WORK/runs/vans-4g-4w.err")
grep -a 'MAIN rows' "$WORK/runs/vans-4g-4w.out" || true
rm -f "$WORK/bench/v4g.txt"
[ "$h4" = "$h1" ] || { say "PAIR13-4G FAIL 4w hash $h4 != 1w $h1"; exit 1; }
say "PAIR13-4G PASS 4w hash=$h4 (= 1w = cfast) peak RSS ${rss} KB wall $el"
