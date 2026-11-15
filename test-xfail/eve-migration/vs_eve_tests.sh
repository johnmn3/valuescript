#!/bin/bash
# vs_eve_tests.sh <vehicle-work-dir> [test-ns ...] — EM4 C4 (and C1's collection rows): eve's own shared tests that need
# eve's types or an allocation, on VS over EM4's vehicle tree (tools/mktree.sh <vehicle-work-dir>) — one test namespace
# a program (all of them in one program tripped the builder: `wasm unreachable` in a deep recursion of the compile,
# 2026-10-18 ET). On this base they cannot run over eve's own tree: the types wait on F1 (held), every allocation on
# JIT-12. Prints each namespace's `N passed, M failed` (VS deftests run as their namespace loads), or how it died.
# VEHICLE, PRE-BRANCH-A.
set -uo pipefail
W="$1"; shift
NSS="${*:-eve.collection-hash-test eve.numeric-tags-test eve.big-value-test eve.sorted-coll-test eve.reference-tag-test}"
O="$W/vs-eve-tests"; mkdir -p "$O"; R="$(cat "$W/roots"):$W/eve/test"
for ns in $NSS; do
  f="$O/${ns//./_}"; printf '(ns em4.run-%s (:require [clojure.test] [%s]))\n' "${ns//./-}" "$ns" > "$f.vs"
  if ( cd "$O" && VS_CLJ_ROOTS="$R" timeout 1800 vs compile "$f.vs" -o "$f.wasm" > "$f.compile.log" 2>&1 ); then
    res="$(cd "$W/eve" && timeout 600 wasmtime run --dir . -W threads=y -W shared-memory=y -W exceptions=y \
             -W max-wasm-stack=67108864 "$f.wasm" 2> "$f.err" | grep -E 'passed, .* failed|FAIL|ERROR in|expected|actual' | tail -12)"
    [ -n "$res" ] || res="RAN, no summary: $(grep -v '^ *[0-9]*: \|^ *at \|^$' "$f.err" | head -3 | tr '\n' ' ' | cut -c1-300)"
    echo "$ns: $res"
  else
    echo "$ns: COMPILE FAILED: $(grep -v '^ *[0-9]*: \|^ *at \|^[IBLZEV] \|^LINK\|^$' "$f.compile.log" | head -4 | tr '\n' ' ' | cut -c1-300)"
  fi
done
