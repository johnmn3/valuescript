#!/bin/bash
# regress.sh <label> <kernel.wasm> — every direct kernel test of the tree over one kernel, one log per test, then one
# summary line per test (its last line that carries a verdict). Not a timing run: single-threaded python + wasmtime.
label="$1"; K="$2"
VS=/home/user/vs-kfix; T=$VS/test/core-census
out=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/struct-defect/r13/$label
mkdir -p "$out"; cd "$out" || exit 1
run() { # name, command…
  local n="$1"; shift
  local t0=$(date +%s)
  V3_KERNEL="$K" timeout 280 "$@" > "$out/$n.log" 2>&1; local rc=$?
  echo "$n rc=$rc $(( $(date +%s) - t0 ))s :: $(grep -E 'PASS|FAIL|passed|failed' "$out/$n.log" | tail -1 | cut -c1-150)"
}
run kernel_struct_seal python3 -I $T/kernel_struct_seal.py
run kernel_flags_ks python3 -I $T/kernel_flags_ks.py
run kernel_v3_hamt python3 -I $T/kernel_v3_hamt.py
run kernel_v3_slot python3 -I $T/kernel_v3_slot.py "$K"
run kernel_v3_vec python3 -I $T/kernel_v3_vec.py
run kernel_v3_wire python3 -I $T/kernel_v3_wire.py "$K"
run kernel_attestation python3 -I $T/kernel_attestation.py "$K"
run kernel_seal_image python3 -I $T/kernel_seal_image.py "$K"
run kernel_merkle_eq python3 -I $T/kernel_merkle_eq.py "$K"
run kernel_merkle_sorted python3 -I $T/kernel_merkle_sorted.py "$K"
run kernel_merkle_canon python3 -I $T/kernel_merkle_canon.py "$K"
run kernel_merkle_verify python3 -I $T/kernel_merkle_verify.py "$K" --quick
run kernel_input_commitment python3 -I $T/kernel_input_commitment.py "$K"
run kernel_direct_seals python3 -I $T/kernel_direct_seals.py "$K"
run ks_flip_direct python3 -I $VS/test/ks-flip/ks_flip_direct.py "$K"
run ks_runtime_direct python3 -I $VS/test/ks-flip/ks_runtime_direct.py "$K" $VS/src/vs/kernel/wasm/runtime.wasm
run ks_route_direct python3 -I $VS/test/ks-route/ks_route_direct.py "$K"
echo "regress $label done"
