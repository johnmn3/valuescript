#!/bin/bash
R=/workspace/image-runner-spike; cd $R; A=vs/src/engine/aot/out; export VS_AOT_CACHE=$R/work/bake/cache-gcc VS_AOT_ENDIVE_JAR=$R/aot-cache/.toolchain/lib/wasm-1.2.0.jar CC=gcc VS_AOT_JOBS=4
W=$R/work/bake/fuse_rows.wasm; echo "load1 $(cut -d' ' -f1 /proc/loadavg)"
s=$(date +%s%N); $A/vs-aot --build $W 2>&1 | tail -2 | cut -c1-200; echo "WALL gcc cold build $(( ($(date +%s%N)-s)/1000000 )) ms"
$A/vs-aot --dir /::/ $W 100000 5 2>&1 | grep -E 'ROW'
