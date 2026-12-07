#!/usr/bin/env bash
# wasm-merge the prepared records (+ import shims, so each host/image import appears once), drop the shims' _h suffix,
# then wasm-opt -O3 (all features: exceptions, threads, shared memory), validate with wasmtime compile. usage: merge.sh <dir>
D=$1; ms() { echo $(( ($(date +%s%N)-$1)/1000000 )); }
python3 mkshim.py $D
t=$(date +%s%N); wasm-merge --all-features --rename-export-conflicts $( (cat $D/shim.args; echo; cat $D/merge.args) | tr '\n' ' ') -o $D/merged-raw.wasm 2> $D/merge.err; rc=$?
echo "WASM-MERGE rc $rc $(ms $t) ms · $(stat -c %s $D/merged-raw.wasm 2>/dev/null) B · record inputs $(cat $D/wat/r*.wasm | wc -c) B"; tail -3 $D/merge.err
t=$(date +%s%N); wasm2wat --enable-all $D/merged-raw.wasm | sed -E 's/\(import "(env|r|h|u|k|l|c)_h" /(import "\1" /' | grep -vE '^  \(export "([^e]|e[^0-9]|e[0-9]+[^0-9"])' > $D/merged.wat && wat2wasm --enable-all $D/merged.wat -o $D/merged.wasm; echo "RENAME rc $? $(ms $t) ms · $(stat -c %s $D/merged.wasm) B"
wasm-objdump -x $D/merged.wasm | grep -E '^(Import|Export|Function|Memory|Global)\['
t=$(date +%s%N); wasm-opt --all-features -O3 $D/merged.wasm -o $D/merged-O3.wasm 2> $D/opt.err; rc=$?
echo "WASM-OPT -O3 rc $rc $(ms $t) ms · $(stat -c %s $D/merged-O3.wasm 2>/dev/null) B"; tail -3 $D/opt.err
wasm-objdump -x $D/merged-O3.wasm | grep -E '^(Import|Export|Function|Memory|Global)\['
for v in merged merged-O3; do t=$(date +%s%N); wasmtime compile -W threads=y,shared-memory=y,exceptions=y -o $D/$v.cwasm $D/$v.wasm && echo "WASMTIME-COMPILE $v ok $(ms $t) ms $(stat -c %s $D/$v.cwasm) B"; done
