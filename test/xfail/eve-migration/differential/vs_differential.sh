#!/bin/bash
# vs_differential.sh <vehicle-work-dir> [kinds...] — EM4 C5 on VS: vs_differential.vs (the kernel and eve in one
# program) compiled over EM4's vehicle tree (tools/mktree.sh <vehicle-work-dir>), then each suite row of the named kinds
# (default: map vec set list atom) run in its own process. Prints one line a row (CLEAN / DIFF / DIED) and a tally.
# The sorted kinds are not in the program: eve.sorted does not compile on this base's builder (its ->T constructors
# redefine the deftype's own, and a call of 4+ arguments to a redefined name gaps — ../probes/redef_wide_call.vs).
# VEHICLE, PRE-BRANCH-A.
set -uo pipefail
D="$(cd "$(dirname "$0")" && pwd)"; W="$1"; shift
KINDS="${*:-map vec set list atom}"
O="$W/vsdiff"; mkdir -p "$O"
( cd "$O" && VS_CLJ_ROOTS="$(cat "$W/roots"):$D/src" vs compile "$D/vs_differential.vs" -o vsdiff.wasm > compile.log 2>&1 ) \
  || { tail -5 "$O/compile.log"; exit 1; }
RUN=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 "$O/vsdiff.wasm")
grep -o ':kind :[a-z-]*, :n [0-9]*, :domain [0-9]*, :seed [0-9]*' "$D/fixtures/kernel-traces.edn" \
  | sed -E 's/:kind :([a-z-]*), :n ([0-9]*), :domain ([0-9]*), :seed ([0-9]*)/\1 \2 \3 \4/' | while read -r kind n dom seed; do
  case " $KINDS " in *" $kind "*) ;; *) continue ;; esac
  out="$(timeout 900 "${RUN[@]}" "$kind" "$n" "$dom" "$seed" 2> "$O/err" | grep -E '^(CLEAN|DIFF|  )')"
  if [ -n "$out" ]; then echo "$out"
  else echo "DIED $kind $n $dom $seed: $(grep -v '^ *[0-9]*:\|^ *at \|^$' "$O/err" | head -2 | tr '\n' ' ' | cut -c1-300)"; fi
done | tee "$O/results.txt"
echo "TALLY clean=$(grep -c '^CLEAN' "$O/results.txt") diff=$(grep -c '^DIFF' "$O/results.txt") died=$(grep -c '^DIED' "$O/results.txt")"
