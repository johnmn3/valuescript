#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
cd $S/t13 && /home/user/valuescript/bin/vs compile jvmstat3.vs -o jvmstat3.wasm > jvmstat3.compile.out 2> jvmstat3.compile.err; echo "COMPILE rc=$?"; grep -E "^(X|V [0-9]+ 0 |unresolved)" jvmstat3.compile.err jvmstat3.compile.out | head
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ jvmstat3.wasm; echo "RUN rc=$?"
