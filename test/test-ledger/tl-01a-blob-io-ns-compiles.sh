#!/usr/bin/env bash
# tl-01a blob-io-ns-compiles — a scratch program requiring `vs.net.blob-io`
# must compile AND its linked module must start on the shipped hostless CLI
# without a RUN-TRIP.
#
# State from a run, 2026-10-14 (integration tip 14a2dffdc2, L14 C1): PASS — it compiles and the linked program starts
# cleanly (tl_01b/c/d PASS in the suite). History, measured 2026-10-11: `vs compile` succeeds (rc 0, LINK-TEMPLATE
# valuescript-core.wasm) but the linked program trips at load —
#   RUN-TRIP form 44 host.construct-0
# at blob_io.vs `(def -platform-state (js/Object.))`: the namespace is a JS
# generator-facade target (`--target net_blob_io`), not hostless-runnable.
# This resolves the plan's NF-2 (§9 vs §14): §9's "neither compile nor run"
# is half-right — it COMPILES, but does not RUN on the shipped CLI.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-01a"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/probe.vs" <<'EOF'
(ns tl-01a-probe (:require [vs.net.blob-io :as b]))
(println (some? b/sha256Hex))
EOF

if ! "$VS_BIN" compile "$tmp/probe.vs" -o "$tmp/probe.wasm" >"$tmp/compile.log" 2>&1; then
  rc=$?
  tl_result "$id" FAIL "compile failed (rc=$rc): $(tail -2 "$tmp/compile.log" | tr '\n' ' ')"
  exit 0
fi
if [ ! -f "$tmp/probe.wasm" ]; then
  tl_result "$id" FAIL "compile rc 0 but no module written"
  exit 0
fi
run_out="$(wasmtime run "${WASMTIME_FLAGS[@]}" "$tmp/probe.wasm" 2>&1)"
if printf '%s' "$run_out" | grep -q 'RUN-TRIP'; then
  trip="$(printf '%s' "$run_out" | grep 'RUN-TRIP' | head -1)"
  tl_result "$id" FAIL "compiles but the linked program trips at load: $trip"
  exit 0
fi
tl_result "$id" PASS "compiles and the linked program starts cleanly"
