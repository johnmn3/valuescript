#!/usr/bin/env bash
# probe-no-hc-import.sh [builder.wasm] [window] — the freshness contract for vs.core/async-to-array.
# Compiles one window of core.vs's first half (the chain's co_a.vs: core.vs up to the program-runtime family COLL
# header) with the builder's `compile pair` verb and reads the record for vs.core/async-to-array: it must exist, validate
# (wasm-validate) and call none of the interop imports h.c0 / h.c1 / h.c2 — THE LINK's DROP_HC rule (vs/toolchain/
# drophc.vs) truncates any member whose module does, and the link then keeps the template's body, which is stale once
# the source changed (check-artifact-freshness rule 4). Prints one line: PROBE async-to-array rec=<k> bytes=<n> hc-calls=<n> valid=<ok|BAD>.
# Exit 0 only for hc-calls=0 and valid. Defaults: the committed builder, window w256:64 (co_a.vs forms 256-319).
set -euo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"
builder="${1:-$VS/src/vs/kernel/wasm/valuescript.wasm}"; window="${2:-w256:64}"
work="${PROBE_WORK:-$(mktemp -d)}"; mkdir -p "$work"
core="$VS/src/vs/core.vs"
cline=$(grep -n -m1 '^;; ── program-runtime family COLL (' "$core" | cut -d: -f1)
head -n $((cline - 1)) "$core" > "$work/co_a.vs"
( cd "$work" && timeout 900 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \
    --dir "$work::/" "$builder" compile pair "$window" co_a.vs > out.txt 2> err.txt ) || { echo "PROBE: compile pair $window rc=$? ($work/err.txt)"; exit 2; }
# the record index of vs.core/async-to-array in the window's p.rec (the stream's tag-1 records, in order)
k=$(python3 - "$work/p.rec" <<'PY'
import sys
b=open(sys.argv[1],'rb').read()
def leb(p):
    r=0;s=0
    while True:
        c=b[p];p+=1;r|=(c&0x7f)<<s;s+=7
        if not c&0x80:return r,p
p=0;k=0;hit=-1
while p<len(b):
    t,p=leb(p)
    if t==0:continue
    if t==1:
        f,p=leb(p);kd,p=leb(p);nl,p=leb(p);nm=b[p:p+nl].decode('latin1');p+=nl
        lc,p=leb(p)
        for _ in range(lc):
            a,p=leb(p);l,p=leb(p);p+=l
        ml,p=leb(p)
        if nm=='vs.core/async-to-array': hit=k
        k+=1
    elif t==2:
        c,p=leb(p)
        for _ in range(c):
            l,p=leb(p);p+=l;_,p=leb(p);_,p=leb(p)
    else: raise SystemExit("bad tag")
print(hit)
PY
)
[ "$k" -ge 0 ] && [ -s "$work/m$k.wasm" ] || { echo "PROBE: no record for vs.core/async-to-array in $window (k=$k)"; exit 2; }
bytes=$(stat -c %s "$work/m$k.wasm")
# h.c0 / h.c1 / h.c2 by name: the import section's `<h.cN>` labels in the disassembly
hc=$(wasm-objdump -d "$work/m$k.wasm" | grep -cE '^ *[0-9a-f]+: .*\| *(call|return_call) [0-9]+ <h\.c[012]>' || true)
if wasm-validate --enable-threads --enable-exceptions --enable-multi-memory "$work/m$k.wasm" 2> "$work/validate.txt"; then v=ok; else v=BAD; fi
echo "PROBE async-to-array rec=$k bytes=$bytes hc-calls=$hc valid=$v (work $work)"
[ "$hc" = 0 ] && [ "$v" = ok ]
