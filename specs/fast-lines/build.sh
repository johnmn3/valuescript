#!/bin/bash
# build.sh TAG — compile bin/TAG.vs with the fastlines tree, transform for vs-mesh
B=/workspace/jobs/vol/1brc/fastlines; V=${V:-$B/tree/vs}; t=$1
( cd $V && VS_COMPILE_CACHE=0 timeout 900 nice -n 10 ./bin/vs compile $B/bin/$t.vs -o $B/bin/$t.wasm ) > $B/runs/build-$t.log 2>&1; rc=$?
echo "build $t rc=$rc"; [ $rc = 0 ] || { grep -a -E "^(X|E) " $B/runs/build-$t.log | head -5; tail -3 $B/runs/build-$t.log; exit $rc; }
( cd $B/bin && python3 -I $V/wasm-threads/transform.py $t.wasm $t.names $t.threads.wasm ) > $B/runs/transform-$t.log 2>&1 || { echo transform failed; exit 1; }
