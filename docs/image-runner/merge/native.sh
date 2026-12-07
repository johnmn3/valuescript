#!/usr/bin/env bash
# The merged module natively: ModC (Java, one resident JVM) -> one C file -> object, host gcc -O2 and clang.wasm -O2 (the
# vs-aot default compiler, R8 x86_64 module). usage: native.sh <dir>...
R=/workspace/image-runner-spike; CP=$R/work/merge/jc:$R/aot-cache/.toolchain/emit-c-35826e10609768c7:$R/aot-cache/.toolchain/lib/wasm-1.2.0.jar
AOT=$R/vs/src/engine/aot; CW=/home/box/.cache/vs/cc-wasm; CWASM=$(ls $CW/llvm-x86_64-o2.*.cwasm | head -1)
ms() { echo $(( ($(date +%s%N)-$1)/1000000 )); }
for D in "$@"; do
  mkdir -p /var/tmp/irs-merge/$(basename $D); ln -sfn /var/tmp/irs-merge/$(basename $D) $D/native   # big C on the root disk
  echo "## $D · $(date '+%H:%M:%S ET') · load1 $(cut -d' ' -f1 /proc/loadavg) · $(df -h /workspace | tail -1 | awk '{print $4}') free"
  t=$(date +%s%N); java -Xss64m -Xmx4g -XX:+UseSerialGC -cp $CP spike.modc.MergeC $D/merged-O3.wasm $D/native/merged-O3.c 1; echo "JVM total $(ms $t) ms"
  t=$(date +%s%N); timeout 1200 gcc -O2 -g0 -w -I$AOT -x c -c $D/native/merged-O3.c -o $D/native/merged-O3.gcc.o; echo "GCC -O2 rc $? $(ms $t) ms $(stat -c %s $D/native/merged-O3.gcc.o 2>/dev/null) B"
  t=$(date +%s%N); timeout 1200 wasmtime run --allow-precompiled -W max-wasm-stack=8388608 --dir /::/ --argv0 clang $CWASM --target=x86_64-unknown-linux-gnu -O2 -g0 -w -I$AOT -I$CW/resource/include -I/usr/include/x86_64-linux-gnu -x c -c $D/native/merged-O3.c -o $D/native/merged-O3.clang.o; echo "CLANG.WASM -O2 rc $? $(ms $t) ms $(stat -c %s $D/native/merged-O3.clang.o 2>/dev/null) B"
done
