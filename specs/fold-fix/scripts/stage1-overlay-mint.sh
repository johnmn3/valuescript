#!/usr/bin/env bash
# stage1: overlay the impl sources (specs/impl-tests) on the specs worktree's vs/, run the structural tests,
# mint the five corpus files with the tree's shipped pair into a copy of the records. Mirrors specs/impl-tests/run-j.sh.
set -uo pipefail
R=/home/user/wt-specs; B=$R/specs/impl-tests; V=$R/vs; W=/home/user/build/impl
export PATH=/usr/local/bin:$PATH
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cd "$R"
say "tools: wasmtime $(wasmtime --version) · wat2wasm $(wat2wasm --version) · node $(node --version)"
for f in core_vars.vs macros.vs analyzer.vs core.vs jit_wasm.vs wasm/backend.vs kernel/wasm/program_runtime.vs kernel/wasm/boot.vs; do
  cp "$B/src/vs/$f" "$V/src/vs/$f"
done
cp "$B/test/vs/"impl_*.vs "$V/test/vs/"; cp "$B/probes/"probe_*.vs "$V/test/vs/"
say "structural tests"
IMPL_VS="$V" python3 "$B/test_scan_rung.py"; IMPL_VS="$V" python3 "$B/test_w2b_defaults.py"
[ -d "$W/records" ] || cp -r "$V/records" "$W/records"
mkdir -p "$W/mint-work"
say "mint start (five files)"
t0=$(date +%s)
(cd "$V" && python3 toolchain/mint-records "$W/mint-work" "$W/records" --into-existing --jobs 4 \
  src/vs/macros.vs=src/vs/macros.vs src/vs/analyzer.vs=src/vs/analyzer.vs \
  src/vs/core.vs=src/vs/core.vs src/vs/jit_wasm.vs=src/vs/jit_wasm.vs src/vs/wasm/backend.vs=src/vs/wasm/backend.vs) \
  > "$W/mint.log" 2>&1; rc=$?
say "mint rc=$rc wall=$(( $(date +%s) - t0 ))s · $(grep -a 'RECORDS-CHECK' "$W/mint.log" | tail -1)"
tail -4 "$W/mint.log"
