#!/usr/bin/env bash
# ModI .vs port, static build vs the current native build, on the same 200 core records (work/modvs/t/l200-nat.txt).
# static: wasm-opt -O3 (all features: exceptions) over the linked modi.wasm (bin/vs compile = modi's records + the core
# records it reaches, already one module), then vs-aot --build (ModC + clang.wasm, the vs-aot default) -> one .so.
R=/workspace/image-runner-spike; M=$R/work/merge/modi; A=$R/vs/src/engine/aot/out; cd $M
ms() { echo $(( ($(date +%s%N)-$1)/1000000 )); }
hdr() { echo "## $1 · $(date '+%H:%M:%S ET') · load1 $(cut -d' ' -f1-3 /proc/loadavg) · foreign wasmtime $(pgrep -c wasmtime) · free $(df -h /workspace | tail -1 | awk '{print $4}')"; }
STEP=${1:-all}
sha256sum modi.wasm ../../modvs/t/modi-native.so
AOT=/var/tmp/irs-merge/modi-aot
if [ $STEP = build ] || [ $STEP = all ]; then
hdr "wasm-opt -O3"; t=$(date +%s%N); wasm-opt --all-features -O3 modi.wasm -o modi-O3.wasm; echo "WASM-OPT rc $? $(ms $t) ms $(stat -c %s modi.wasm) -> $(stat -c %s modi-O3.wasm) B"
hdr "vs-aot --build modi-O3.wasm (ModC + clang.wasm)"; t=$(date +%s%N); VS_AOT_CACHE=$AOT VS_AOT_JOBS=4 timeout 2400 $A/vs-aot --build modi-O3.wasm 2>&1 | tail -2; echo "BUILD rc $? $(ms $t) ms"
fi
SO=$(find $AOT -name module.so | head -1); echo "STATIC SO $SO $(stat -c %s $SO) B"
if [ $STEP = build ]; then exit 0; fi
for r in 1 2; do
  hdr "per-record/current native build run $r"; t=$(date +%s%N); $A/vs-load --dir /::/ $R/work/modvs/t/modi-native.so modi.wasm --batch list-pr-$r.txt > pr-$r.out 2> pr-$r.err; echo "RUN current rc $? wall $(ms $t) ms"
  hdr "static O3 native build run $r"; t=$(date +%s%N); $A/vs-load --dir /::/ $SO modi-O3.wasm --batch list-st-$r.txt > st-$r.out 2> st-$r.err; echo "RUN static rc $? wall $(ms $t) ms"
done
for a in pr-1 pr-2 st-1 st-2; do p=0; f=0; for x in out-$a/*.vsi; do b=$(basename $x); if cmp -s $x $R/work/modvs/core/ref/$b; then p=$((p+1)); else f=$((f+1)); fi; done; echo "GATE vs Java ModI $a: identical $p differ $f of $(ls out-$a | wc -l)"; done
grep -h 'translate' pr-1.err | awk '{s+=$(NF-1)} END{print "translate ms sum (current, run 1):", s}'; grep -h 'translate' st-1.err | awk '{s+=$(NF-1)} END{print "translate ms sum (static, run 1):", s}'
