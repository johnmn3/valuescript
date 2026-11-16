#!/usr/bin/env bash
# Compile multi-bodied/teavm/host/wasmtime_host.c (+ eve_region.c, late_host)
# and run a TeaVM wasm-gc module.
# The C API is stock wasmtime v50.0.1, built from the released source
# with cargo feature gc-copying only (no in-tree wasmtime patches),
# staged at /tmp/c1-tools/wasmtime-v50.0.1-stock-c-api — the base-compare
# script's CAPI section builds it. Override with WASMTIME_CAPI. The
# stock `wasmtime` CLI cannot supply teavmJso.
#
#   bash multi-bodied/teavm/host/wasmtime_host.sh classes.wasm [args...]
#
# Per-backend compile knobs (wasmtime C host / official v50 C API only):
#   WASMTIME_OPT=size (default)  official API: wasmtime_config_cranelift_opt_level_set
#                                (WASMTIME_OPT_LEVEL_SPEED_AND_SIZE); CLI: -O opt-level=s
#   WASMTIME_REGALLOC=single_pass (default)
#                                official API: wasmtime_config_cranelift_flag_set
#                                (config, "regalloc_algorithm", "single_pass")
#                                CLI: -O regalloc-algorithm=single-pass
#   WASMTIME_PARALLEL=0          official API: wasmtime_config_parallel_compilation_set(false)
# Override with WASMTIME_OPT=none or WASMTIME_REGALLOC=backtracking.
# Node / V8 TurboFan ignores these; see late-host.mjs.
set -eu
ROOT=$(cd "$(dirname "$0")" && pwd)
API=${WASMTIME_CAPI:-/tmp/c1-tools/wasmtime-v50.0.1-stock-c-api}
OUT=${WASMTIME_HOST_BIN:-/tmp/c1-tools/wasmtime_host}
# Defaults for the C host and late_host.c (they share this engine).
export WASMTIME_OPT="${WASMTIME_OPT:-size}"
export WASMTIME_REGALLOC="${WASMTIME_REGALLOC:-single_pass}"
if [ ! -f "$API/include/wasmtime/conf.h" ] || [ ! -f "$API/lib/libwasmtime.so" ]; then
  echo "wasmtime_host.sh: $API is not a staged stock wasmtime C API (need include/wasmtime/conf.h and lib/libwasmtime.so)" >&2
  exit 5
fi
if grep -q wasmtime_config_collector_set "$API/include/wasmtime/config.h" 2>/dev/null; then
  echo "wasmtime_host.sh: $API still declares wasmtime_config_collector_set; refusing a patched C API. Rebuild stock v50 with --features gc-copying." >&2
  exit 5
fi
# Official v50.0.1 prebuilt C API (and v50 conf.h.in) have no collector setter
# and no WASMTIME_FEATURE_GC_COPYING (the feature list is only GC / GC_DRC /
# GC_NULL). Auto is then DRC: a 6,113,316 B core with opt-s + single_pass +
# parallel=0 was killed at 4,220 MB / 57 s (01:50:13 ET) and, uncapped, at
# 6.0–6.9 GB. WASMTIME_COLLECTOR=copying is silently ignored. The base-compare
# stamps .gc-copying only after cargo --features gc-copying, which is when
# Auto selects Copying. Refuse anything else so C2/probe cannot burn DRC.
if [ ! -f "$API/.gc-copying" ] || [ "$(cat "$API/.stock-features" 2>/dev/null)" != "gc-copying" ]; then
  echo "wasmtime_host.sh: $API is not the stock v50 C API built with --features gc-copying (need .gc-copying stamp and .stock-features=gc-copying). Official prebuilt x86_64-linux-c-api is DRC. Rebuild via base-compare; do not point WASMTIME_CAPI at the official tarball." >&2
  exit 5
fi
cc -O2 -I"$API/include" -o "$OUT" "$ROOT/wasmtime_host.c" "$ROOT/eve_region.c" "$ROOT/late_host.c" "$ROOT/late_asm.c" \
  -L"$API/lib" -lwasmtime -lm -ldl -pthread
export LD_LIBRARY_PATH="$API/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# E2 / ember #24: a 17 MB roundtrip image compiled to a 1.2 GB .cwasm at
# 9.5 GB RSS and then segfaulted in the same process when the host went
# on to instantiate. Compile-only in this process, then re-exec on the
# sibling .cwasm so the run starts from a clean RSS. C/D steps get the
# same split: first call writes the cache, later calls just deserialize.
IMG=${1-}; shift || true
if [ -n "${IMG:-}" ] && [ "${WASMTIME_COMPILE_ONLY:-}" != 1 ] && [ "${WASMTIME_SERIALIZE:-}" != 0 ]; then
  case "$IMG" in
    *.cwasm) ;;
    *)
      CWASM="${IMG}.cwasm"
      if [ ! -f "$CWASM" ] || [ "$IMG" -nt "$CWASM" ]; then
        echo "[host] compile-only $IMG -> $CWASM" >&2
        WASMTIME_COMPILE_ONLY=1 "$OUT" "$IMG" || exit $?
      fi
      exec "$OUT" "$CWASM" "$@"
      ;;
  esac
fi
exec "$OUT" "$IMG" "$@"
