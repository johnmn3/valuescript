#!/bin/bash
# build.sh <tree> <tag> <src.vs> : compile with <tree>'s in-tree pair, thread-transform, precompile. One log per tag.
set -uo pipefail
B=$1; tag=$2; src=$3; O=/home/user/w/bin; LOG=/home/user/w/runs/build-$tag.log
export PATH=$HOME/.local/bin:$HOME/.local/wabt139/node_modules/.bin:$PATH
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
{ echo "$(ts) BUILD $tag tree=$B pair=$(sha256sum $B/src/vs/kernel/wasm/valuescript.wasm | cut -c1-12) core=$(sha256sum $B/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-12) src=$(sha256sum $src | cut -c1-12)"
  [ "$src" = "$O/$tag.vs" ] || cp "$src" "$O/$tag.vs"
  a=$(date +%s.%N)
  ( cd "$B" && VS_COMPILE_CACHE=0 timeout 900 ./bin/vs compile "$O/$tag.vs" -o "$O/$tag.wasm" ) 2>&1; rc=$?
  echo "$(ts) COMPILE rc=$rc $(echo "$(date +%s.%N) - $a" | bc)s wasm=$(wc -c < $O/$tag.wasm 2>/dev/null)"
  [ $rc = 0 ] || { echo "DIE compile rc=$rc"; exit 1; }
  python3 -I "$B/wasm-threads/transform.py" "$O/$tag.wasm" "$O/$tag.names" "$O/$tag.threads.wasm" 2>&1; rc=$?
  echo "$(ts) TRANSFORM rc=$rc"; [ $rc = 0 ] || { echo "DIE transform rc=$rc"; exit 1; }
  ( cd $O && env -i PATH="$PATH" HOME="$HOME" VS_MESH_PRECOMPILE_ONLY=1 timeout 600 python3 "$B/term/hosts/wasmtime/vs-mesh" "$O/$tag.threads.wasm" --workers 1 ) 2>&1; rc=$?
  echo "$(ts) PRECOMPILE rc=$rc"; [ $rc = 0 ] || { echo "DIE precompile rc=$rc"; exit 1; }
  echo "$(ts) BUILD-DONE $tag"
} > $LOG 2>&1
tail -3 $LOG
