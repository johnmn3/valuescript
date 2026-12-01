#!/bin/bash
# gate-e.sh <name> <ref>: fresh depth-1 clone, no aot/out, fresh XDG_CACHE_HOME; bin/vs typed as a user types it.
n=$1; ref=$2; d=/workspace/jcb-r/g/$n; rm -rf "$d"; mkdir -p "$d"
git clone -q --depth 1 -b "$ref" https://github.com/johnmn3/valuescript.git "$d/repo" || exit 1
cd "$d/repo"; export XDG_CACHE_HOME=$d/cache; mkdir -p $XDG_CACHE_HOME
echo "commit $(git rev-parse HEAD) aot/out: $(ls -d spike/chicory-selfhost/aot/out 2>/dev/null || echo none)"
t(){ local s=$(date +%s%N); out=$("$@" 2>$d/err); rc=$?; local e=$(( ($(date +%s%N)-s)/1000000 )); echo "$1 ${*:2} -> '$out' rc=$rc ${e} ms load $(cut -d' ' -f1 /proc/loadavg)"; }
t bin/vs -e "(+ 1 2 3)"; tail -3 $d/err
t bin/vs -e "(+ 1 2 3)"; tail -3 $d/err
for i in 1 2 3 4 5; do t bin/vs -e "(+ 1 2 3)"; done
cw=$(ls $XDG_CACHE_HOME/vs/run-e-leg/*/*/e.cwasm | head -1); echo "entry $cw"
for i in 1 2 3; do t wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$PWD::/" --allow-precompiled "$cw"; done
