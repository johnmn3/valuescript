#!/usr/bin/env bash
# flat-probe.sh <namespace> [<eve-root>] [<label>] — does ValueScript compile a program that only REQUIRES <namespace>
# of eve? A one-line probe in a fresh scratch directory, compiled by the shipped CLI (`bin/vs compile probe.vs -o
# probe.wasm`) with VS_EVE_ROOT naming the eve tree; when it links, the module is run. Prints one PROBE line, the
# first refusal exactly as the compiler printed it, the unresolved callees the link named, and the run's output.
# A measurement instrument: it changes nothing in either tree.
set -uo pipefail
VS="${VS_TREE:-/home/user/valuescript}"
ns="$1"; eve="${2:-/home/user/eve-0932-pin}"; label="${3:-default}"
S="${PROBE_SCRATCH:-/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/probes}"
d="$S/$(printf '%s' "$ns" | tr './' '__')-$label-$(date +%s%N | cut -c1-13)"
mkdir -p "$d" && cd "$d" || exit 1
if [ -n "${PROBE_FILE:-}" ]; then cp "$PROBE_FILE" probe.vs
elif [ -n "${PROBE_BODY:-}" ]; then printf '%s\n' "$PROBE_BODY" > probe.vs
else printf '(ns flatprobe.main (:require [%s]))\n(println "LOADED %s")\n' "$ns" "$ns" > probe.vs; fi
t0=$(date +%s)
# PROBE_ENV: more environment for the compile, space-separated NAME=value words (the session posture:
#   PROBE_ENV="VS_CLI_HOST=embed VS_CLI_COMPILE=session"); PROBE_ROOTS: VS_CLJ_ROOTS for it (a test root read before eve's)
# shellcheck disable=SC2086
env ${PROBE_ENV:-} ${PROBE_ROOTS:+VS_CLJ_ROOTS=$PROBE_ROOTS} VS_EVE_ROOT="$eve" timeout "${PROBE_TIMEOUT:-1200}" "$VS/bin/vs" compile probe.vs -o probe.wasm > compile.out 2> compile.err; rc=$?
t1=$(date +%s)
sz=0; [ -f probe.wasm ] && sz=$(wc -c < probe.wasm)
echo "PROBE ns=$ns label=$label eve=$(git -C "$eve" rev-parse --short HEAD 2>/dev/null) vs=$(git -C "$VS" rev-parse --short HEAD) compile-rc=$rc wall=$((t1-t0))s wasm=${sz}B dir=$d ${PROBE_ENV:+env=[$PROBE_ENV]}"
echo "  receipts(stdout): $(tr '\n' ' ' < compile.out | cut -c1-200)"
first="$(grep -n -m1 -E '^(X|G) |^V [0-9]+ 0 |trap|TRIP|out of memory|FATAL|^vs: |rror' compile.err | cut -c1-900)"
[ -n "$first" ] && echo "  FIRST-REFUSAL: $first"
nx=$(grep -c -E '^X ' compile.err); nv=$(grep -c -E '^V [0-9]+ 0 ' compile.err); nu=$(grep -c 'unresolved callee' compile.err)
echo "  rows: X=$nx V-gapped=$nv unresolved-callee=$nu; stderr lines=$(wc -l < compile.err)"
grep -E '^(WINDOWED|L |LINK-TEMPLATE)' compile.err | cut -c1-300 | sed 's/^/  /' | head -4
if [ "$nu" -gt 0 ]; then
  echo "  unresolved callees (distinct names, by count):"
  grep -o 'unresolved callee [^,]*' compile.err | sort | uniq -c | sort -rn | head -40 | sed 's/^/    /'
fi
if [ "$rc" != 0 ]; then echo "  stderr tail:"; grep -v '^W ' compile.err | tail -6 | cut -c1-700 | sed 's/^/    /'; fi
if [ "$rc" = 0 ] && [ -f probe.wasm ]; then
  r0=$(date +%s%N)
  timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$d::/" probe.wasm > run.out 2> run.err; rrc=$?
  r1=$(date +%s%N)
  echo "  RUN rc=$rrc wall=$(( (r1-r0)/1000000 ))ms"
  head -20 run.out | cut -c1-400 | sed 's/^/    out: /'
  head -8 run.err | cut -c1-600 | sed 's/^/    err: /'
fi
exit 0
