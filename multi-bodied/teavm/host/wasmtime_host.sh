#!/usr/bin/env bash
# Compile multi-bodied/teavm/host/wasmtime_host.c (+ eve_region.c) and run
# a TeaVM wasm-gc module.
# The C API is the pinned build: wasmtime v50.0.1 + the in-tree collector
# patch (host/wasmtime-c-api-collector.patch), staged at
# /tmp/c1-tools/wasmtime-v50.0.1-collector-c-api — the ladder script's
# CAPI section builds it (BASE-18). No stock release declares the
# collector / gc-heap config functions the host calls, so a stock tree
# is refused loudly below. Override with WASMTIME_CAPI. The stock
# `wasmtime` CLI cannot supply teavmJso.
#
#   bash multi-bodied/teavm/host/wasmtime_host.sh classes.wasm [args...]
set -eu
ROOT=$(cd "$(dirname "$0")" && pwd)
API=${WASMTIME_CAPI:-/tmp/c1-tools/wasmtime-v50.0.1-collector-c-api}
OUT=${WASMTIME_HOST_BIN:-/tmp/c1-tools/wasmtime_host}
grep -q wasmtime_config_collector_set "$API/include/wasmtime/config.h" 2>/dev/null || {
  echo "wasmtime_host.sh: $API is not the pinned C API (v50.0.1 + collector patch): no wasmtime_config_collector_set in its config.h" >&2
  exit 5
}
cc -O2 -I"$API/include" -o "$OUT" "$ROOT/wasmtime_host.c" "$ROOT/eve_region.c" \
  -L"$API/lib" -lwasmtime -lm -ldl -pthread
export LD_LIBRARY_PATH="$API/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$OUT" "$@"
