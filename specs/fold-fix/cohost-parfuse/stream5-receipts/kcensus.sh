#!/usr/bin/env bash
# K1 census for the two stale kernel ports (stream 8 handover recipe step 2), one at a time
set -uo pipefail
cd /home/user/valuescript
for port in boot program_runtime; do
  t0=$(date +%s)
  KERNEL_KEYSTREAM=1 bash toolchain/kernel-census src/vs/kernel/wasm/$port.vs k1 .work/k/ke.wasm .work/k/$port > /home/user/w/k/$port.census.log 2>&1
  echo "census $port rc $? $(( $(date +%s)-t0 )) s · $(tail -2 /home/user/w/k/$port.census.log | tr '\n' ' ')"
done
