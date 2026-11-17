#!/usr/bin/env bash
# G1.9 — build bench2 from this tree and run it on the wasmtime 50 C host.
#
# Do not run this where MemAvailable is under 20 GiB. On 2026-11-11 the
# compile of the previous 14,249,902-byte image died inside
# wasmtime_module_new: anon-rss 15,270,716 kB, total-vm 16,805,028 kB,
# constraint=CONSTRAINT_MEMCG. The process had not reached main, so the
# RSS of a finished compile was not measured. 20 GiB is only a floor
# above that death point, not a claim that 20 GiB finishes the compile.
#
# Disk floor is 4 GiB free on /. The module print alone was 117 MB; the
# C API tarball and the build work dir sit on top of the tree that is
# already checked out.
#
# Knobs (read by wasmtime_host.c). MathHello (64,288 bytes): default
# 50,080 kB, WASMTIME_PARALLEL=0 38,368 kB, WASMTIME_OPT=none 70,020 kB,
# WASMTIME_POOLING=1 52,032 kB.
# bench2, one attempt, WASMTIME_PARALLEL=0, Cranelift speed, G19_AS_CAP
# 13958643712 (13 GiB): VmHWM 12,874,488 kB, VmPeak 13,607,140 kB, then
# "memory allocation of 139280 bytes failed", exit 134. Did not reach
# main. Parallel-off is not the host default. The largest body is
# teavm@initializer, 1,172,181 bytes.
# G19_AS_CAP skips the 20 GiB floor and applies prlimit --as to the host.
#
# Usage, from the repo root or from anywhere:
#   bash multi-bodied/teavm/jobs/g19-wasmtime.sh [wasm-args...]
# Default wasm args are "1" (one rep of every bench2 row).
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
echo "=== df -h / ==="
df -h /
echo "=== free -g ==="
free -g || free -m || true
avail_kb=$(awk '/MemAvailable/{print $2}' /proc/meminfo)
free_kb=$(df -Pk / | awk 'NR==2 { print $4 }')
echo "MemAvailable_kB $avail_kb  disk_free_kB $free_kb"
# G19_AS_CAP is an RLIMIT_AS in bytes for the wasmtime host only. Set it
# when the machine is under 20 GiB so the compile cannot take the box down.
# The 20 GiB floor stays when no cap is set.
if [ -n "${G19_AS_CAP:-}" ]; then
  echo "G19_AS_CAP $G19_AS_CAP (prlimit --as on the host; 20 GiB floor skipped)"
else
  if [ "$avail_kb" -lt 20971520 ]; then
    echo "refusing: MemAvailable is under 20 GiB. bench2 wasmtime_module_new died at 15.3 GiB RSS and was still compiling." >&2
    exit 3
  fi
fi
if [ "$free_kb" -lt 4194304 ]; then
  echo "refusing: less than 4 GiB free on /." >&2
  exit 3
fi

API=${WASMTIME_CAPI:-/tmp/c1-tools/wasmtime-v50.0.1-stock-c-api}
if [ ! -f "$API/include/wasmtime/conf.h" ] || [ ! -f "$API/lib/libwasmtime.so" ]; then
  echo "refusing: the stock wasmtime C API (v50.0.1 + --features gc-copying) is not staged at $API." >&2
  echo "Build it once: stock wasmtime v50.0.1 source, cargo build --release -p wasmtime-c-api --features gc-copying (the base-compare script's CAPI section does exactly this). No in-tree wasmtime patches." >&2
  exit 3
fi
if grep -q wasmtime_config_collector_set "$API/include/wasmtime/config.h" 2>/dev/null; then
  echo "refusing: $API still declares wasmtime_config_collector_set (a patched C API)." >&2
  exit 3
fi
cc -O2 -I"$API/include" -o /tmp/wasmtime_host  "$HERE/host/wasmtime_host.c" "$HERE/host/eve_region.c" "$HERE/host/late_host.c" "$HERE/host/late_asm.c" \
  -L"$API/lib" -lwasmtime -lm -ldl -pthread
export LD_LIBRARY_PATH="$API/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

WORK=${G19_WORK:-/tmp/g19-w}
OUT=${G19_OUT:-/tmp/g19-out}
RECORD_ARGS="0 none" HEAP=${HEAP:-4g} bash "$HERE/build.sh" "$WORK" bench2 "$OUT" "$HERE/bench/src"
echo "classes.wasm $(sha256sum "$OUT/classes.wasm")"

args=("$@")
if [ ${#args[@]} -eq 0 ]; then args=(1); fi
echo "=== wasmtime bench2 ${args[*]} WASMTIME_PARALLEL=${WASMTIME_PARALLEL:-} WASMTIME_OPT=${WASMTIME_OPT:-speed} ==="
if [ -n "${G19_AS_CAP:-}" ]; then
  exec prlimit --as="$G19_AS_CAP" -- /tmp/wasmtime_host "$OUT/classes.wasm" "${args[@]}"
fi
exec /tmp/wasmtime_host "$OUT/classes.wasm" "${args[@]}"
