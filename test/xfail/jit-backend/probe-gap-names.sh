#!/bin/bash
# L12 C2 (JIT-03) gate line: a gapped top-level form names its defn and its form kind on stderr, in a `G` row after the
# `V` row (the V row names only the emitter's trip, `vs.jit-wasm/emit-gap`). boot.vs print_g: `G <form> <kind> <def name>`.
# The gapping shape is a property store on a map literal, `(set! (.-p {}) 1)`: jit_wasm.vs w5-emit-set-bang gaps a set! whose target is a
# property outside a host-call frame ("var / other target -> slab/heap store (DISPOSITION)"); MEASURED 2026-10-14 (round 5, chain18's gen2 + the
# analyzer and jit_wasm.vs members): rc 77, `V 0 0 2833 vs.jit-wasm/emit-gap`. It replaces the earlier five-capture immediately-applied
# closure, which B1 (round 5: the pack's local is declared now, every spelling compiles and answers) and the C7 rewrite (the plain `fn`) no longer
# leave gapping -- when a shape of this kind compiles, point the gapping half at another form the emitter still gaps. It sits beside a defn that
# reads a local of the let, which $def_hoist leaves in place so it can be named. Run from vs/:
#   bash test/xfail/jit-backend/probe-gap-names.sh
# PASS: a `G <form> NLET <...>gk` row is printed after the V row (rc 77); FAIL otherwise.
set -uo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
src='(let [x 1] (defn gk [] x) (println (set! (.-p {}) 1)))'
out="$(cd "$T" && "$VS/bin/vs" -e "$src" 2>&1)"; rc=$?
if printf '%s\n' "$out" | grep -qE '^G [0-9]+ NLET .*gk$'; then echo "PASS probe-gap-names rc=$rc: $(printf '%s\n' "$out" | grep -m1 -E '^G ')"; exit 0; fi
echo "FAIL probe-gap-names rc=$rc: $(printf '%s\n' "$out" | grep -m3 -E '^(V|G|X|L) ' | tr '\n' '|')"; exit 1
