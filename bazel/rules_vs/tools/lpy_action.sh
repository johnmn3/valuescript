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

# Spawn grant (official :lpy 5-name grant). Instantiation links only granted
# preview1 imports; ungranted-only names are renamed to lpy_denied_preview1___
# and satisfied by unreachable stubs. LPY_GRANT=off skips this (diagnostic
# only — do not package with it off). The original WASM digest is what --digest
# checks, above; the patched copy has a different digest and is used only to run.
GRANT_PRELOAD=""
if [ "${LPY_GRANT:-on}" != "off" ]; then
  HERE=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
  GRANT_DIR="${LPY_GRANT_DIR:-$HERE/lpy-grant}"
  if [ ! -f "$GRANT_DIR/stubs.wasm" ] || [ ! -f "$GRANT_DIR/denied-names.txt" ] || [ ! -f "$GRANT_DIR/patch_imports.py" ]; then
    echo "lpy_action.sh: missing grant files under $GRANT_DIR" >&2
    exit 2
  fi
  DIGEST_NOW=$(sha256sum "$WASM" | awk '{print $1}')
  CACHE="${LPY_GRANT_CACHE:-${TMPDIR:-/tmp}/lpy-grant-cache}/$DIGEST_NOW"
  mkdir -p "$CACHE"
  PATCHED="$CACHE/python.granted.wasm"
  STUBS="$CACHE/stubs.wasm"
  if [ ! -f "$PATCHED" ] || [ ! -f "$STUBS" ]; then
    cp -f "$GRANT_DIR/stubs.wasm" "$STUBS"
    cp -f "$WASM" "$PATCHED"
    python3 "$GRANT_DIR/patch_imports.py" "$PATCHED" "$GRANT_DIR/denied-names.txt"
  fi
  WASM="$PATCHED"
  GRANT_PRELOAD="--preload lpy_denied_preview1___=$STUBS"
fi

# Guest layout: prefix at /, compile script at /tools/lpy_compile.py, plus any --dir the caller pre-arranged
# by placing sources under the working directories passed after --.
WASMTIME="${WASMTIME:-wasmtime}"
STACK="${LPY_WASM_STACK:-8388608}"

# Collect guest preopens from env LPY_DIRS="host::guest host2::guest2"
# Always map prefix to /, and the compile script's directory to /tools.
CMD="$WASMTIME run --wasm max-wasm-stack=$STACK --wasi preview2"
if [ -n "$GRANT_PRELOAD" ]; then
  CMD="$CMD $GRANT_PRELOAD"
fi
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

# Host-relative Bazel action paths (bazel-out/..., external/...) are not
# visible inside the WASI guest: LPY_PREFIX is preopened at /, and the
# compile script at /tools. Map the execroot (cwd under no-sandbox) to
# /execroot and rewrite path-taking flags that are not already absolute
# (the box/venue harnesses pass /work and /out via LPY_DIRS — leave those).
EXECROOT=$(pwd)
CMD="$CMD --dir $EXECROOT::/execroot"

n=0
while [ $# -gt 0 ]; do
  case "$1" in
    --out|--src|--unit-digest|--action-key|--out-artifact-manifest|--out-artifact|--out-caps-manifest|--dep-unit|--digests-out)
      n=$((n + 1)); eval "arg$n=\"\$1\""
      shift
      if [ $# -lt 1 ]; then
        echo "lpy_action.sh: missing value for path flag" >&2
        exit 2
      fi
      case "$1" in
        /*) mapped=$1 ;;
        *)  mapped="/execroot/$1" ;;
      esac
      n=$((n + 1)); eval "arg$n=\"\$mapped\""
      shift
      ;;
    *)
      n=$((n + 1)); eval "arg$n=\"\$1\""
      shift
      ;;
  esac
done
i=1
set --
while [ "$i" -le "$n" ]; do
  eval "set -- \"\$@\" \"\$arg$i\""
  i=$((i + 1))
done

# The narrowed python.wasm has no cli/environment imports, so wasmtime
# --env / argv do not reach the guest. The runtime reads NUL-separated
# __lpy_argv and __lpy_environ from a preopen instead (defaults baked
# in if the files are missing: argv0 + PYTHONHASHSEED=0 etc.).
HARNESS="${LPY_HARNESS:-${TMPDIR:-/tmp}/lpy-harness-$$}"
mkdir -p "$HARNESS"
{
  printf '%s\0' "cross-build/wasm32-wasip1/python.wasm"
  printf '%s\0' "/tools/$COMPILE_BASE"
  for a in "$@"; do
    printf '%s\0' "$a"
  done
} > "$HARNESS/__lpy_argv"
{
  printf 'PYTHONHASHSEED=%s\0' "${PYTHONHASHSEED:-0}"
  printf 'SOURCE_DATE_EPOCH=%s\0' "${SOURCE_DATE_EPOCH:-0}"
  printf 'PYTHONDONTWRITEBYTECODE=1\0'
  if [ -n "$SITE" ]; then
    printf 'PYTHONPATH=/site\0'
  fi
} > "$HARNESS/__lpy_environ"
CMD="$CMD --dir $HARNESS::/lpy-harness"

# shellcheck disable=SC2086
exec $CMD $ENV_ARGS "$WASM" /tools/"$COMPILE_BASE" "$@"
