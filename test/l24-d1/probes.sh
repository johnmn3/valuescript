#!/usr/bin/env bash
# probes.sh <builder.wasm> [probe…] — the l24-d1 probe set (U1.1, model-migration Act 1), run on a NAMED builder.
#
# For each probe vs/test/l24-d1/probes/<p>.vs (default: all, in the ledger's order): compile it with the named builder,
# wasm-validate the linked module, run it, and print ONE line:
#     <probe> expected <x> got <y> VALID|INVALID|NOMODULE rc N [compile-rc C] [TIMEOUT …]
# <x> is the probe's `;; expect:` line; <y> is the run's stdout, lines joined with " · " (stderr's last line when the
# run printed nothing). The header names the builder's path and sha256 prefix: every verdict line belongs to it.
#
# The builder is selected the way the launcher reads it — vs/scripts/vs-wasm-leg:
#     ARTIFACT="${VALUESCRIPT_PATH:-${VSROOT}/src/vs/kernel/wasm/valuescript.wasm}"
# so this script exports VALUESCRIPT_PATH=<builder> and calls THIS tree's vs-wasm-leg --cli (not the installed `vs`,
# which may resolve to another checkout). The compile's own validation is turned off (VS_COMPILE_VALIDATE=0) so that
# wasm-validate --enable-all is the one validity verdict and an invalid module is still left to read.
# Every compile and run is bounded by `timeout 120`; a 124 is recorded as TIMEOUT.
# Scratch: $PROBES_OUT (default <vsroot>/.work/u1.1/probes-<sha16>), one <p>.wasm/.out/.err/.cerr per probe.
set -uo pipefail

[ $# -ge 1 ] || { echo "usage: $0 <builder.wasm> [probe…]" >&2; exit 2; }
B="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
[ -f "$B" ] || { echo "builder absent: $B" >&2; exit 3; }
shift
HERE="$(cd "$(dirname "$0")" && pwd)"
VSROOT="$(cd "$HERE/../.." && pwd)"
LEG="$VSROOT/scripts/vs-wasm-leg"
SHA="$(sha256sum < "$B" | cut -c1-16)"
OUT="${PROBES_OUT:-$VSROOT/.work/u1.1/probes-$SHA}"
mkdir -p "$OUT"
PROBES=("$@")
[ ${#PROBES[@]} -gt 0 ] || PROBES=(hello noans kw p1 p2 p3 p4 p5 p6 p7 p8 p9 q1 q2 q3 q4 q5 q6 q7 q8 np np2 dv dva lv1 th1 w1 w2 w3 w4 cap1 hs1 st1)

echo "# l24-d1 probes · builder $B · sha256 $SHA · $(TZ=America/New_York date '+%Y-%m-%d %I:%M %p ET')"
for p in "${PROBES[@]}"; do
  src="$HERE/probes/$p.vs"
  [ -f "$src" ] || { echo "$p expected ? got (no such probe) NOMODULE rc 2 builder $SHA"; continue; }
  exp="$(sed -n 's/^;; expect: //p' "$src" | head -1)"
  w="$OUT/$p.wasm"; rm -f "$w"
  ( cd "$OUT" && VALUESCRIPT_PATH="$B" VS_COMPILE_VALIDATE=0 timeout 120 bash "$LEG" --cli compile "$src" -o "$w" ) \
    > "$OUT/$p.cout" 2> "$OUT/$p.cerr"
  crc=$?
  note=""; [ $crc = 124 ] && note=" TIMEOUT(compile)"
  if [ ! -s "$w" ]; then
    last="$(tail -1 "$OUT/$p.cerr" 2>/dev/null; tail -1 "$OUT/$p.cout" 2>/dev/null)"
    echo "$p expected $exp got [compile: $(printf '%s' "$last" | tr '\n' ' ' | cut -c1-160)] NOMODULE rc - compile-rc $crc$note builder $SHA"
    continue
  fi
  if wasm-validate --enable-all "$w" > "$OUT/$p.val" 2>&1; then v=VALID
  else v="INVALID($(head -1 "$OUT/$p.val" | cut -c1-140))"; fi
  ( cd "$OUT" && timeout 120 wasmtime run -W exceptions=y -W shared-memory=y "$w" ) > "$OUT/$p.out" 2> "$OUT/$p.err"
  rc=$?
  [ $rc = 124 ] && note="$note TIMEOUT(run)"
  got="$(awk 'NF { printf "%s%s", (n++ ? " · " : ""), $0 }' "$OUT/$p.out")"
  if [ -z "$got" ]; then
    got="[stderr: $(grep -m1 -E 'wasm trap|RUN-TRIP|unreachable|out of bounds' "$OUT/$p.err" | sed 's/^ *//' | cut -c1-140)]"
  elif [ $rc != 0 ]; then
    got="$got [stderr: $(grep -m1 -E 'wasm trap|RUN-TRIP|unreachable|out of bounds' "$OUT/$p.err" | sed 's/^ *//' | cut -c1-140)]"
  fi
  if [ $rc != 0 ] && [ -f "$OUT/$p.names" ]; then
    # the trap's first three backtrace frames, named through the program's <stem>.names (index<TAB>name)
    at="$(grep -oE 'wasm function [0-9]+' "$OUT/$p.err" | head -3 | grep -oE '[0-9]+' \
          | while read -r i; do awk -F'\t' -v i="$i" '$1==i { print $2; exit }' "$OUT/$p.names"; done | paste -sd' ' - | sed 's/ / <- /g')"
    [ -z "$at" ] || got="$got [at $at]"
  fi
  echo "$p expected $exp got $got $v rc $rc compile-rc $crc$note builder $SHA"
done
