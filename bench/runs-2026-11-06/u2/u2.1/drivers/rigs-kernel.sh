#!/bin/bash
# c-speed U2.1: the kernel-alone rigs on the REBUILT kernel (U2.1-CHANGES.md §1a's gates) and on the INSTALLED kernel as the
# control, plus the verifications the last kernel landing recorded (kernel-provenance.json "verified"). One run each.
# Logs: vs/bench/runs-2026-11-06/u2/u2.1/build/rigs-kernel/<rig>.{new,old}.log and a summary line per rig.
set -u -o pipefail
S=/tmp/claude-0/-home-user/2b6d9dec-31e8-56ec-aff2-43aa014210c0/scratchpad
R=/home/user/atom.broker; V=$R/vs; NEW=$S/u2.1/krb/kernel.wasm; OLD=$V/src/vs/kernel/wasm/kernel.wasm
L=$V/bench/runs-2026-11-06/u2/u2.1/build/rigs-kernel; mkdir -p $L
export PATH=$S/wasmtime-dl/wasmtime-v45.0.1-x86_64-linux:$R/node_modules/.bin:$PATH
ts(){ TZ=America/New_York date '+%H:%M:%S'; }
cd $V
run(){ local name=$1; shift
  for side in new old; do
    k=$NEW; [ $side = old ] && k=$OLD
    timeout 600 python3 -I "$@" "${k}" > $L/$name.$side.log 2>&1; rc=$?
    echo "$(ts) ET RIG $name $side rc=$rc · $(grep -E '^[A-Z0-9-]+: |PASS$|FAIL$' $L/$name.$side.log | tail -1 | cut -c1-140)"
  done; }
echo "$(ts) ET BEGIN kernel rigs · new $(sha256sum < $NEW | cut -c1-16) · old $(sha256sum < $OLD | cut -c1-16)"
# each rig takes the kernel as its first positional argument; the wrappers put it last via "$@" "${k}" — reorder for those that need it first
runk(){ local name=$1 script=$2; shift 2
  for side in new old; do
    k=$NEW; [ $side = old ] && k=$OLD
    timeout 600 python3 -I $script "$k" "$@" > $L/$name.$side.log 2>&1; rc=$?
    echo "$(ts) ET RIG $name $side rc=$rc · $(tail -1 $L/$name.$side.log | cut -c1-160)"
  done; }
runk pscr_backstop wasm-threads/tests/kernel_direct_pscr_backstop.py
runk sstruct_tuple wasm-threads/tests/kernel_direct_sstruct_tuple.py
runk hm_build wasm-threads/tests/kernel_direct_hm_build.py
runk veclin wasm-threads/tests/kernel_direct_veclin.py
runk veclin_from_slots wasm-threads/tests/kernel_direct_veclin.py from_slots
runk refused_hold wasm-threads/tests/kernel_direct_refused_hold.py
runk transient_owner wasm-threads/tests/kernel_direct_transient_owner.py
runk ks_flip_direct test/ks-flip/ks_flip_direct.py
runk ks_runtime_direct test/ks-flip/ks_runtime_direct.py $V/src/vs/kernel/wasm/runtime.wasm
runk ks_route_direct test/ks-route/ks_route_direct.py
echo "$(ts) ET DONE kernel rigs"
