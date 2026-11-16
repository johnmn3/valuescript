#!/bin/bash
# the second transpile (the kernel edits final): every edited or new kernel function, K1; then the probe kernel
# (ksplice.py) and the direct kernel tests over it
set -u
SP=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/struct-defect/kcheck
VS=/home/user/vs-kfix
NEW="_struct_p,_struct_sealed,_struct_seal_pending,_ser_struct,_veq_struct,ss_shape_seal,ss_unsealed"
FNS="_struct_p _struct_sealed _struct_seal_pending _ser_struct _ser_walk _slot_image _seq_tier1_bits _veq_kind _veq_struct eve_val_eq _seal_bits_store ss_shape_seal shape_register_q ss_unsealed struct_put struct_put_f64 struct_set_mut _ats_claim eve_hdr_flags"
rm -rf "$SP/w2"
"$SP/kdriver.sh" "$VS" "$SP/w2" $FNS || { echo "run2: transpile failed"; exit 1; }
git -C "$VS" rev-parse --short HEAD; git -C "$VS" status --short | head -5
frags=""; for f in $FNS; do frags="$frags $SP/w2/fn-$f.wat"; done
python3 -I "$SP/ksplice.py" "$VS/src/vs/kernel/wasm/kernel.wasm" "$SP/w2/skeleton.txt" "$SP/w2/names.txt" "$SP/w2/kernel-probe.wasm" "$NEW" $frags || { echo "run2: splice failed"; exit 1; }
sha256sum "$SP/w2/kernel-probe.wasm"
echo "=== kernel_struct_seal.py over the probe kernel"
V3_KERNEL="$SP/w2/kernel-probe.wasm" python3 -I "$VS/test/core-census/kernel_struct_seal.py"; echo "rc=$?"
