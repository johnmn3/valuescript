#!/usr/bin/env bash
# tl-02a coordinator-ns-compiles — a scratch program requiring
# `vs.net.coordinator` must compile and link without a WALLED verdict.
#
# State from a run, 2026-10-14 (integration tip 14a2dffdc2, L14 C1/C2): PASS — it compiles and links (tl_02b/c/d PASS in the
# suite, against tl-fixtures/stub-broker). History, measured 2026-10-11: `vs compile` exits rc 77 with
#   V 20 0 3105 vs.jit-wasm/emit-gap
# and writes no module — the namespace does not compile on the wasm leg
# (this is the §9 half of the plan's NF-2 that holds: coordinator neither
# compiles nor runs on the shipped CLI).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-02a"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/probe.vs" <<'EOF'
(ns tl-02a-probe (:require [vs.net.coordinator :as c]))
(println (some? c/createAtom))
EOF

"$VS_BIN" compile "$tmp/probe.vs" -o "$tmp/probe.wasm" >"$tmp/compile.log" 2>&1
rc=$?
if [ "$rc" = "0" ]; then
  if [ -f "$tmp/probe.wasm" ]; then
    tl_result "$id" PASS "compiles and links"
  else
    tl_result "$id" FAIL "compile rc 0 but no module written"
  fi
  exit 0
fi
gap="$(grep -o 'V [0-9]* 0 [0-9]* [a-z0-9./-]*' "$tmp/compile.log" | head -1)"
tl_result "$id" FAIL "compile rc=$rc, no module linked${gap:+ ($gap)}"
