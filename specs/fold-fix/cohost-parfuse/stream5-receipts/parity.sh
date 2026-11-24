#!/usr/bin/env bash
# parity.sh <port> — kernel-encode-parity for one K1 port re-encode (dsl-emit K1 → wat2wasm → per-defn body compare)
set -uo pipefail
cd /home/user/valuescript; p=$1; d=.work/k/$p
t0=$(date +%s)
KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit $d/wat-port.wasm src/vs/kernel/wasm/$p.vs $d/port.wat $d/emit > $d/emit.log 2>&1 || { echo "parity $p: dsl-emit rc $? $(tail -2 $d/emit.log)"; exit 1; }
wat2wasm --enable-threads --enable-exceptions $d/port.wat -o $d/port.wasm > $d/wat2wasm.log 2>&1 || { echo "parity $p: wat2wasm failed $(tail -2 $d/wat2wasm.log)"; exit 1; }
python3 toolchain/kernel-encode-parity $d/port.wasm $d/encode.out > $d/parity.log 2>&1; rc=$?
echo "parity $p rc $rc $(( $(date +%s)-t0 )) s · $(tail -1 $d/parity.log)"
