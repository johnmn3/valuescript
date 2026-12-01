#!/bin/bash
# gate-c.sh <name> <tree>: the built launcher (<tree>/spike/chicory-selfhost/aot/out/vs) as `vs` on PATH, fresh XDG_CACHE_HOME
n=$1; r=$2; d=/workspace/jcb-r/g/$n; rm -rf "$d"; mkdir -p "$d/cache"
export PATH=$r/spike/chicory-selfhost/aot/out:$PATH XDG_CACHE_HOME=$d/cache; cd "$r"
echo "commit $(git rev-parse HEAD) vs=$(command -v vs) status: $(git status --porcelain | wc -l) dirty lines"
t(){ local s=$(date +%s%N); out=$("$@" 2>$d/err); rc=$?; local e=$(( ($(date +%s%N)-s)/1000000 )); echo "$* -> '$out' rc=$rc ${e} ms load $(cut -d' ' -f1 /proc/loadavg)"; }
t vs -e "(+ 1 2 3)"; tail -3 $d/err
for i in 1 2 3 4 5 6; do t vs -e "(+ 1 2 3)"; done
e=$(dirname $(ls $XDG_CACHE_HOME/vs/run-e/*/prog.threads.wasm | head -1)); echo "entry $e: $(cat $e/commit 2>/dev/null)"
for i in 1 2 3; do t $(cat $e/embedder) mesh $e/prog.threads.wasm --workers $(nproc); done
