#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
$S/bin/cm.sh $S/t8 marg 3
# --aot: the precompiled module's whole-process wall against the plain one's (3 each), on the marg module
cd $S/t8 && if [ -f marg.wasm ]; then
  wasmtime compile -W threads=y -W shared-memory=y -W exceptions=y marg.wasm -o marg.cwasm && ls -la marg.wasm marg.cwasm
  TIMEFORMAT="AOT-WALL plain %R s"
  for i in 1 2 3; do time wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ marg.wasm > /dev/null; done
  TIMEFORMAT="AOT-WALL cwasm %R s"
  for i in 1 2 3; do time wasmtime run --allow-precompiled -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ marg.cwasm > /dev/null; done
fi
