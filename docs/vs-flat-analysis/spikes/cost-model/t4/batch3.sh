#!/usr/bin/env bash
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
$S/bin/cm.sh $S/t4 hints 3
# the A/B emitter and the gap report, over the u16 probe (a copy, its own directory)
mkdir -p $S/t4/bytes $S/t4/why
cp $S/t3/u16.vs $S/t4/bytes/u16b.vs && sed -i 's/(ns cm.u16 /(ns cm.u16b /' $S/t4/bytes/u16b.vs
VS_UNI_FRAME=bytes CM_INLINE=0 $S/bin/cm.sh $S/t4/bytes u16b 3
cp $S/t3/u16.vs $S/t4/why/u16w.vs && sed -i 's/(ns cm.u16 /(ns cm.u16w /' $S/t4/why/u16w.vs
VS_UNI_FRAME=why CM_INLINE=0 $S/bin/cm.sh $S/t4/why u16w 1
echo "== UNI-GAP lines of the why compile:"; grep -h "UNI-GAP" $S/t4/why/u16w.compile.out $S/t4/why/u16w.compile.err | sort | uniq -c | head -40
# --aot: the precompiled module's load, against the plain one's (wall of the whole process, 3 each)
cd $S/t3 && if [ -f u16.wasm ]; then
  wasmtime compile -W threads=y -W shared-memory=y -W exceptions=y u16.wasm -o u16.cwasm && ls -la u16.wasm u16.cwasm
  TIMEFORMAT="AOT-WALL plain %R s"
  for i in 1 2 3; do time wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ u16.wasm > /dev/null; done
  TIMEFORMAT="AOT-WALL cwasm %R s"
  for i in 1 2 3; do time wasmtime run --allow-precompiled -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ u16.cwasm > /dev/null; done
fi
