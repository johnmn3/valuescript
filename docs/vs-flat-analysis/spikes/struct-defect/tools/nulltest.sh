#!/bin/bash
# THE INSTRUMENT'S NULL TEST: eight functions the patch does NOT touch, emitted by the same driver from the same tree
# and spliced over the committed kernel. If the committed kernel.wasm is this source's K1 build, the result is the
# committed kernel's own module, byte for byte (compared after one wasm2wat/wat2wasm round trip of each).
set -u
SP=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/struct-defect/kcheck
VS=/home/user/vs-kfix
FNS="init_block_extcid struct_alloc struct_get struct_set seal_block vec_seal_pending _ser_slot tkr slot_store eve_seal_eq _seal_sha0 shape_register"
"$SP/kdriver.sh" "$VS" "$SP/w2" $FNS | grep -v "driver compiled" || exit 1
frags=""; for f in $FNS; do frags="$frags $SP/w2/fn-$f.wat"; done
mkdir -p "$SP/null"
python3 -I "$SP/ksplice.py" "$VS/src/vs/kernel/wasm/kernel.wasm" "$SP/w2/skeleton.txt" "$SP/w2/names.txt" "$SP/null/kernel-null.wasm" "" $frags | sed 's|/tmp/[^ ]*/||' || exit 1
F="--enable-threads --enable-exceptions --enable-multi-memory"
wasm2wat $F "$VS/src/vs/kernel/wasm/kernel.wasm" -o "$SP/null/committed.wat" && wat2wasm $F "$SP/null/committed.wat" -o "$SP/null/committed-roundtrip.wasm"
echo "committed kernel       $(sha256sum < "$VS/src/vs/kernel/wasm/kernel.wasm" | cut -c1-16) $(stat -c %s "$VS/src/vs/kernel/wasm/kernel.wasm") B"
echo "committed, round trip  $(sha256sum < "$SP/null/committed-roundtrip.wasm" | cut -c1-16) $(stat -c %s "$SP/null/committed-roundtrip.wasm") B"
echo "12 untouched replaced  $(sha256sum < "$SP/null/kernel-null.wasm" | cut -c1-16) $(stat -c %s "$SP/null/kernel-null.wasm") B"
cmp "$SP/null/committed-roundtrip.wasm" "$SP/null/kernel-null.wasm" && echo "NULL TEST: IDENTICAL" || echo "NULL TEST: DIFFERENT"
