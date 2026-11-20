#!/usr/bin/env bash
# Run the compiled boot program with the REPL attached, a .repl script on stdin. /home/user is preopened at /, so
# paths in a script are /atom.broker/... and /src/cohost/...; VS_REPL_PATH lets the session `require` cohost's sources.
#   bash tools/run-repl.sh <script.repl> [module.wasm]
set -u
SCRIPT="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
MOD="${2:-/root/workspace/vs-cohost/build/vs_cohost_repl.wasm}"
cd /home/user && exec wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \
  --dir "/home/user::/" --env VS_REPL_ATTACH=1 --env VS_REPL_PATH=/johnmn3/cohost.cljc/src ${COHOST_TWIN_STRIP_INLINE:+--env COHOST_TWIN_STRIP_INLINE=$COHOST_TWIN_STRIP_INLINE} ${COHOST_TWIN_ALLOC_ID:+--env COHOST_TWIN_ALLOC_ID=$COHOST_TWIN_ALLOC_ID} "$MOD" < "$SCRIPT"
