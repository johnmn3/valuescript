#!/usr/bin/env bash
# binary-native spike — the J build + proof driver (docs/binary-native-spike/SPEC.md §4-5).
# Modeled on bench/geomean/j-smoke.sh (the Nov 20-21 2026 bench sittings' driver shape):
# clone the branch on J, run the named subsets at BASE (shipped pair) and at the spike TIP
# (after the priced build legs), bank every log under $HOME/binary-native-J/.
# The clone directory MUST be named `vs` — the toolchain resolves its layout from it.
set -uo pipefail
OUT="$HOME/binary-native-J"; mkdir -p "$OUT"
export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"
command -v wasmtime >/dev/null 2>&1 || {
  curl -fsSL https://wasmtime.dev/install.sh | bash >/dev/null 2>&1 || true
  export PATH="$HOME/.wasmtime/bin:$PATH"; }
cd "$HOME/binary-native-J" && rm -rf vs base
git clone --branch spike/binary-native https://github.com/johnmn3/valuescript.git vs 2>&1 | tail -1
cd vs || exit 1
TIP=$(git rev-parse HEAD); echo "spike tip: $TIP" | tee "$OUT/tip.txt"
BASE=6b3cda03e7d2bc451b248bdede1f92b09e81dd3b
npm install --no-audit --no-fund > "$OUT/npm.log" 2>&1; echo "npm rc=$?"
export PATH="$PWD/node_modules/.bin:$PATH"
SUBSETS="string_units_pairing numerics_strings hi_bytes_model hi_slurp_spit_options clojure_string file_range"
run_subsets() { # $1 = label
  for t in $SUBSETS; do
    echo "== $1 $t"
    timeout 1800 bin/vs test "$t" 2>&1 | tail -2
    echo "rc=${PIPESTATUS[0]}"
  done
}
# ---- BASE verdicts (the base tree's own shipped pair; no build) ----
git worktree add ../base "$BASE" > "$OUT/worktree.log" 2>&1
( cd ../base && run_subsets BASE ) > "$OUT/base-tests.log" 2>&1
echo "base tests done"
# ---- SPIKE build legs (procedure.md §3 landing order; prices in toolchain/prices.tsv) ----
exec > "$OUT/build.log" 2>&1
set -x
mkdir -p .work
KERNEL_KEYSTREAM=1 bash scripts/kernel-rebuild .work/kernel.wat; echo "KERNEL_REBUILD_RC=$?"
wat2wasm --enable-threads --enable-exceptions --enable-multi-memory .work/kernel.wat -o src/vs/kernel/wasm/kernel.wasm; echo "WAT2WASM_RC=$?"
KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build runtime; echo "RUNTIME_LEG_RC=$?"
mkdir -p .work/mint && cp -r records .work/mint/records
VS_DECOMMISSIONED_FLOW=1 python3 toolchain/mint-records .work/mint .work/mint/records --into-existing --serial src/vs/core.vs=src/vs/core.vs src/vs/kernel_collections.vs=src/vs/kernel_collections.vs; echo "MINT_RC=$?"
rsync -a --delete .work/mint/records/ records/
python3 toolchain/records.py check records; echo "RECORDS_CHECK_RC=$?"
python3 toolchain/records.py linkstream "$PWD" .work/stream; echo "LINKSTREAM_RC=$?"
toolchain/byform-link .work/link .work/stream; echo "BYFORM_LINK_RC=$?"
toolchain/byform-land .work/link "$TIP"; echo "BYFORM_LAND_RC=$?"
ls .work/link/land/
cp .work/link/land/* src/vs/kernel/wasm/; echo "LAND_COPY_RC=$?"
bash scripts/check-unresolved-callees; echo "CALLEES_RC=$?"
set +x
exec > "$OUT/tip-tests.log" 2>&1
run_subsets TIP
echo "== TIP binary_native_spike"
timeout 1800 bin/vs test binary_native_spike 2>&1 | tail -3
echo "proof rc=${PIPESTATUS[0]}"
# shell witness for proof (a): the file the test wrote, hash-compared out here
PF=$(find "$HOME/binary-native-J" -name binary_native_proof_a.bin 2>/dev/null | head -1)
if [ -n "$PF" ]; then
  echo "proof file: $PF"
  sha256sum "$PF"
  python3 -c "import hashlib; print(hashlib.sha256(bytes([1,0,255,195,40])+b'AB'+bytes([0])).hexdigest(), 'expected')"
else
  echo "proof file binary_native_proof_a.bin NOT FOUND"
fi
echo BINARY-NATIVE-JOB-DONE
