#!/bin/bash
# kdriver.sh <vs-tree> <work-dir> <fn-name>… — the kernel leg's own transpile, for NAMED functions only (a static check
# of a kernel edit, no kernel build): compiles and links scripts/kernel-rebuild's driver (vs-to-wat.vs over the tree's
# kernel sources), then emits `count`, `skeleton` and one `fns <index> 1` fragment per named function, K1 (--keystream),
# exactly the text kernel-rebuild would emit for that body. The head of this script is kernel-rebuild's own (lines
# 37-78 at valuescript e62199fce), with the tree and the work dir given. Tooling, not product code.
set -u
VS=$1; W=$2; shift 2
ART=$VS/src/vs/kernel/wasm/valuescript.wasm
DRV=$VS/src/vs/kernel/wasm/vs-to-wat.vs
mkdir -p "$W"
WT="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864"
KSARG="--keystream"
source <(sed -n '/^ns_requires()/,/^}/p;/^ns_requires_raw()/,/^}/p;/^lib_roots()/,/^}/p;/^lib_path()/,/^}/p;/^file_dialect()/,/^}/p;/^requires_of()/,/^}/p;/^lib_chain()/,/^}/p;/^art_table()/,/^}/p;/^art_has_ns()/,/^}/p;/^code_text()/,/^}/p;/^eve_vs_roots()/,/^}/p' "$VS/scripts/vs-wasm-leg")
VSROOT=$VS; ARTIFACT=$ART; LIBS_DIR="${VS%/*}/libs"; WASMTIME=${WASMTIME_BIN:-wasmtime}
cp "$DRV" "$W/"
for l in $(lib_chain "$W/vs-to-wat.vs"); do cat "$l"; printf '\n'; done > "$W/pre.vs"
t0=$(date +%s); rc=0
if [ ! -s "$W/vs-to-wat.wasm" ]; then
  $WT --dir "$W::/" --dir "$(dirname "$ART")::/vs1" --dir "$W::/vs1-lib" "$ART" \
      compile link "$(basename "$ART")" test pre.vs vs-to-wat.vs > "$W/compile.log" 2>&1
  rc=$?
fi
if [ $rc -ne 0 ] || [ ! -s "$W/vs-to-wat.wasm" ]; then echo "kdriver: driver compile rc=$rc"; tail -5 "$W/compile.log"; exit 1; fi
echo "kdriver: driver compiled + linked in $(( $(date +%s) - t0 )) s ($(wc -c < "$W/vs-to-wat.wasm") B)"
frag() { local f=$1; shift
  $WT --dir "$W::/" "$W/vs-to-wat.wasm" "$f" "$@" > "$W/run-$f.log" 2>&1; local r=$?
  if [ $r -ne 0 ] || [ ! -e "$W/$f" ]; then echo "kdriver: fragment '$*' rc=$r"; tail -8 "$W/run-$f.log" | cut -c1-600; return 1; fi; }
t0=$(date +%s); frag count.txt count --light $KSARG || exit 1; echo "kdriver: $(cat "$W/count.txt") function bodies ($(( $(date +%s) - t0 )) s)"
t0=$(date +%s); frag skeleton.txt skeleton || exit 1; echo "kdriver: skeleton $(wc -c < "$W/skeleton.txt") B ($(( $(date +%s) - t0 )) s)"
grep -oE '\(wasm/defn-? [^ ]+' "$W/skeleton.txt" | awk '{print $2}' > "$W/names.txt"
echo "kdriver: $(wc -l < "$W/names.txt") defns in the skeleton"
fail=0
for nm in "$@"; do
  idx=$(grep -nxF -- "$nm" "$W/names.txt" | head -1 | cut -d: -f1)
  [ -n "$idx" ] || { echo "kdriver: $nm: NOT IN THE MODULE"; fail=1; continue; }
  i=$(( idx - 1 )); t0=$(date +%s)
  if frag "fn-$nm.wat" fns "$i" 1 --light $KSARG; then echo "kdriver: $nm index $i emitted $(wc -c < "$W/fn-$nm.wat") B ($(( $(date +%s) - t0 )) s)"; else fail=1; fi
done
exit $fail
