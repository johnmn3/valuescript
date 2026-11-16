#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
cd $S/t11 && /home/user/valuescript/bin/vs compile counts.vs -o counts.wasm > counts.compile.out 2> counts.compile.err; echo "COMPILE rc=$?"; grep -E "^(X|V [0-9]+ 0 )" counts.compile.err | head
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ counts.wasm; echo "RUN rc=$?"
