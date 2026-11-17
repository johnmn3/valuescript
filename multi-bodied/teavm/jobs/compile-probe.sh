#!/usr/bin/env bash
# J-pins compile-memory probe for a TeaVM wasm-gc image on the pinned C host.
# Usage: bash compile-probe.sh IMAGE.wasm   (IMAGE.wasm.cwasm is left by the first row that compiles)
# Env: WASMTIME_CAPI (stock v50 C API dir, default as wasmtime_host.sh),
#      PROBE_CAP_MB (kill a row at this RSS, default 12500 = under a 13.9 GB memcg death;
#                    base-compare.sh exports 10240 so the 10 GB gate is honoured on the base-compare),
#      PROBE_ROWS  (space-separated subset of: sp bt), default "sp bt".
# Every row is compile-only (WASMTIME_COMPILE_ONLY=1), copying collector, PARALLEL=0.
# Default Cranelift knobs (wasmtime backend only; official C API / CLI):
#   WASMTIME_OPT=size        -> wasmtime_config_cranelift_opt_level_set(SPEED_AND_SIZE)
#                               official CLI: -O opt-level=s
#   WASMTIME_REGALLOC=single_pass on row `sp` (backtracking on row `bt`)
#                               -> wasmtime_config_cranelift_flag_set(..., "regalloc_algorithm", ...)
#                               official CLI: -O regalloc-algorithm=single-pass
# Node / V8 TurboFan does not take these flags; late-host.mjs is unchanged.
# The C API is stock v50.0.1 built with --features gc-copying; no wasmtime patches.
# wasmtime_host.sh refuses an official prebuilt C API tarball (Auto is DRC;
# v50 conf.h has no FEATURE_GC_COPYING). This probe *is* the C2 compile host.
# Prints: function-size census, then per row `ROW name rc peakMB secs cwasm bytes` with a
# 10 s RSS timeline, so the failing phase (translate vs emit/serialize) is visible even when killed.
# If sibling part*.wasm files sit next to IMAGE (AOT late partitions), each is compiled
# and serialized one at a time after IMAGE, so peak ≈ max(core, largest partition).
# Set PROBE_PARTS=0 to skip them.
set -u
IMG=$1; HERE=$(cd "$(dirname "$0")" && pwd); H="$HERE/../host"
CAP=${PROBE_CAP_MB:-12500}; ROWS=${PROBE_ROWS:-sp bt}
echo "== census"; python3 "$H/wasm-funcstats.py" "$IMG" | grep -E "^(funcs|>)"
echo "== mem"; free -m | sed -n 2p; (cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory.swap.max 2>/dev/null | tr '\n' ' '); echo
export WASMTIME_GC_HEAP=536870912 WASMTIME_COLLECTOR=copying WASMTIME_PARALLEL=0 WASMTIME_OPT=size WASMTIME_COMPILE_ONLY=1

compile_one() {
  local img=$1 row=$2
  rm -f "$img.cwasm"
  case $row in
    sp) export WASMTIME_REGALLOC=single_pass;;
    bt) export WASMTIME_REGALLOC=backtracking;;
  esac
  local t0=$(date +%s)
  bash "$H/wasmtime_host.sh" "$img" > "$img.probe-$row.log" 2>&1 & local P=$!
  local peak=0 tl="" n=0 killed=0 rc=0
  while kill -0 $P 2>/dev/null; do
    local pid=$(pgrep -P $P wasmtime_host 2>/dev/null | head -1); pid=${pid:-$P}
    local r=$(awk '/VmRSS/{print int($2/1024)}' /proc/$pid/status 2>/dev/null)
    if [ -n "$r" ]; then
      [ "$r" -gt "$peak" ] && peak=$r
      n=$((n+1)); [ $((n%10)) -eq 0 ] && tl="$tl ${n}s:${r}"
      if [ "$r" -gt "$CAP" ]; then kill -9 $pid $P 2>/dev/null; killed=1; break; fi
    fi
    sleep 1
  done
  wait $P 2>/dev/null; rc=$?
  echo "ROW $row img=$(basename "$img") rc=$rc killed_at_cap=$killed peakMB=$peak secs=$(( $(date +%s)-t0 )) cwasm=$(stat -c %s "$img.cwasm" 2>/dev/null || echo none)"
  echo "   timeline MB:$tl"; grep -a "COMPILE-" "$img.probe-$row.log" | sed 's/^/   /'
  [ -f "$img.cwasm" ]
}

PARTS=""
if [ "${PROBE_PARTS:-1}" != 0 ]; then
  shopt -s nullglob
  PARTS=$(ls "$(dirname "$IMG")"/part*.wasm 2>/dev/null | sort)
  shopt -u nullglob
fi
if [ -n "$PARTS" ]; then
  echo "== parts"; echo "$PARTS" | while read -r f; do echo "   $f $(stat -c %s "$f") bytes"; done
fi

okrow=""
for row in $ROWS; do
  if compile_one "$IMG" "$row"; then
    okrow=$row
    break
  fi
done
if [ -z "$okrow" ]; then
  echo "PROBE-RESULT: no row compiled under ${CAP} MB"; exit 3
fi

if [ -n "$PARTS" ]; then
  fail=0
  for p in $PARTS; do
    if compile_one "$p" "$okrow"; then
      :
    else
      echo "PROBE-RESULT: partition $p failed under ${CAP} MB"; fail=1
    fi
  done
  if [ "$fail" -ne 0 ]; then exit 3; fi
  echo "PROBE-RESULT: row $okrow compiled core and $(echo "$PARTS" | wc -w) late partitions; $IMG.cwasm ready"
  exit 0
fi
echo "PROBE-RESULT: row $okrow compiled; $IMG.cwasm ready"
exit 0
