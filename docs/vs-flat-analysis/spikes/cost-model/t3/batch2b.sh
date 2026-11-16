#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
$S/bin/cm.sh $S/t3 u16 3
echo "== the defmacro variant, plain compile (expected: refused, rc 75)"
cd $S/t3m && /home/user/valuescript/bin/vs compile u16m.vs -o u16m.wasm > plain.out 2> plain.err; echo "plain compile rc=$?"; grep -E "^X " plain.err | head -3
echo "== the defmacro variant, VS_CLI_HOST=embed VS_CLI_COMPILE=session"
VS_CLI_HOST=embed VS_CLI_COMPILE=session /home/user/valuescript/bin/vs compile u16m.vs -o u16m.wasm > ses.out 2> ses.err; rc=$?; echo "session compile rc=$rc"; tail -5 ses.err | cut -c1-300
if [ $rc = 0 ] && [ -f u16m.wasm ]; then for i in 1 2 3; do echo "-- run plain $i"; wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ u16m.wasm; done; fi
