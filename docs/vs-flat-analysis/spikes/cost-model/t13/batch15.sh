#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
cd $S/t13 && /home/user/valuescript/bin/vs compile jvmstat2.vs -o jvmstat2.wasm > jvmstat2.compile.out 2> jvmstat2.compile.err; echo "COMPILE rc=$?"; grep -E "^(X|V [0-9]+ 0 |unresolved)" jvmstat2.compile.err jvmstat2.compile.out | head
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ jvmstat2.wasm; echo "RUN rc=$?"
