#!/bin/sh
# Bazel / host shim that execs the compile payload (lpy_compile.py) inside
# python.wasm under wasmtime. This is not a gate: hashing, comparison, staging,
# and the two-dir determinism check live in vs.toolchain.check-lpy-determinism.
# The payload is Python because Basilisp is a Python compiler and must run in
# the wasm CPython sister. Speaks: lpy_action.sh --wasm PATH --prefix DIR --compile PATH [wasmtime flags implied] -- <lpy_compile.py args>
# wasmtime must be on PATH. The prefix is the slim CPython WASI tree (Lib/,
# cross-build/wasm32-wasip1/python.wasm, optional site/).
set -eu

WASM=""
PREFIX=""
COMPILE=""
EXPECTED_DIGEST=""
SITE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --wasm) WASM="$2"; shift 2 ;;
    --prefix) PREFIX="$2"; shift 2 ;;
    --compile) COMPILE="$2"; shift 2 ;;
    --digest) EXPECTED_DIGEST="$2"; shift 2 ;;
    --site) SITE="$2"; shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done

# Venue / no-sandbox fallback: LPY_PREFIX is the CPython WASI tree.
if [ -z "$PREFIX" ]; then
  PREFIX="${LPY_PREFIX:-}"
fi
if [ -z "$WASM" ]; then
  if [ -n "${LPY_WASM:-}" ]; then
    WASM="$LPY_WASM"
  elif [ -n "$PREFIX" ]; then
    WASM="$PREFIX/cross-build/wasm32-wasip1/python.wasm"
  fi
fi

if [ -z "$WASM" ] || [ -z "$PREFIX" ] || [ -z "$COMPILE" ]; then
  echo "usage: lpy_action.sh --wasm python.wasm --prefix PREFIX --compile lpy_compile.py [--digest SHA256] [--site SITE] -- <compile args>" >&2
  echo "  (or set LPY_PREFIX / LPY_WASM in the environment)" >&2
  exit 2
fi

if [ -n "$EXPECTED_DIGEST" ]; then
  GOT=$(sha256sum "$WASM" | awk '{print $1}')
  if [ "$GOT" != "$EXPECTED_DIGEST" ]; then
    echo "python.wasm digest mismatch: got $GOT want $EXPECTED_DIGEST" >&2
    exit 1
  fi
fi

if [ -z "$SITE" ] && [ -d "$PREFIX/site" ]; then
  SITE="$PREFIX/site"
fi

# Guest layout: prefix at /, compile script at /tools/lpy_compile.py, plus any --dir the caller pre-arranged
# by placing sources under the working directories passed after --.
WASMTIME="${WASMTIME:-wasmtime}"
STACK="${LPY_WASM_STACK:-8388608}"

# Collect guest preopens from env LPY_DIRS="host::guest host2::guest2"
# Always map prefix to /, and the compile script's directory to /tools.
CMD="$WASMTIME run --wasm max-wasm-stack=$STACK --wasi preview2"
CMD="$CMD --argv0 cross-build/wasm32-wasip1/python.wasm"
CMD="$CMD --dir $PREFIX::/"

# Map the compile script
COMPILE_DIR=$(cd "$(dirname "$COMPILE")" && pwd)
COMPILE_BASE=$(basename "$COMPILE")
CMD="$CMD --dir $COMPILE_DIR::/tools"

if [ -n "$SITE" ]; then
  CMD="$CMD --dir $SITE::/site"
fi

# Additional preopens: LPY_DIRS is space-separated host::guest
if [ -n "${LPY_DIRS:-}" ]; then
  for m in $LPY_DIRS; do
    CMD="$CMD --dir $m"
  done
fi

export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-0}"
export PYTHONHASHSEED="${PYTHONHASHSEED:-0}"
export PYTHONDONTWRITEBYTECODE=1

ENV_ARGS="--env SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH --env PYTHONHASHSEED=$PYTHONHASHSEED --env PYTHONDONTWRITEBYTECODE=1"
if [ -n "$SITE" ]; then
  ENV_ARGS="$ENV_ARGS --env PYTHONPATH=/site"
fi

# shellcheck disable=SC2086
exec $CMD $ENV_ARGS "$WASM" /tools/"$COMPILE_BASE" "$@"
