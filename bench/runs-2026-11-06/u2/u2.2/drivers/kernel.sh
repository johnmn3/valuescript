#!/bin/bash
# U2.2 COPY (L-TOOL, DRV row, PLAN SS8.3 TOOL-5): repointed from u2.1/drivers -- S= is durable ~/workspace scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session scratchpad and home paths are gone. Bodies are U2.1's, unchanged.
# c-speed U2.1, THE KERNEL LEG (procedure.md §3 "The kernel's build mode"): KERNEL_KEYSTREAM=1 kernel-rebuild in a fresh dir,
# window 160 (kernel-provenance.json's method), assembled with wat2wasm --enable-threads --enable-exceptions --enable-multi-memory,
# the census (ks_lowered), then the runtime leg. Writes into the scratchpad; the integrator installs after the rigs pass.
# Logs: vs/bench/runs-2026-11-06/u2/u2.2/build/kernel.log (+ the rebuild dir's own logs).
set -u -o pipefail
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}; V=$R/vs; K=$S/u2.2/krb; L=$V/bench/runs-2026-11-06/u2/u2.2/build
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
mkdir -p $L; rm -rf $K; mkdir -p $K
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
log(){ echo "$(ts) ET $*" | tee -a $L/kernel.log; }
log "BEGIN kernel leg · HEAD $(git -C $R rev-parse --short HEAD) (+ the working tree's kernel sources) · builder $(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) · load $(cut -d' ' -f1-3 /proc/loadavg)"
( cd $R && git diff --stat HEAD -- vs/src/vs/kernel/wasm/*.vs ) | tail -3 | tee -a $L/kernel.log
t0=$EPOCHREALTIME
( cd $V && KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$K/dir bash scripts/kernel-rebuild $K/kernel.wat 160 ) > $L/kernel-rebuild.log 2>&1; rc=$?
log "kernel-rebuild rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) $(tail -2 $L/kernel-rebuild.log | tr '\n' ' ' | cut -c1-200)"
[ $rc = 0 ] && [ -s $K/kernel.wat ] || { log "STOP kernel-rebuild"; exit 1; }
wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $K/kernel.wat -o $K/kernel.wasm 2> $L/kernel-wat2wasm.log || { log "STOP wat2wasm: $(head -3 $L/kernel-wat2wasm.log | tr '\n' ' ')"; exit 1; }
ks=$(wasm-objdump -x -j Export $K/kernel.wasm | grep -c '"ks_lowered"')
log "kernel.wasm $(sha256sum < $K/kernel.wasm | cut -c1-16) $(stat -c %s $K/kernel.wasm) B · census ks_lowered=$ks ($( [ "$ks" -ge 1 ] && echo K1 || echo PLAINTEXT))"
[ "$ks" -ge 1 ] || { log "STOP: plaintext kernel"; exit 1; }
t0=$EPOCHREALTIME
( cd $V && KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build --out $K runtime ) > $L/runtime-leg.log 2>&1; rc=$?
log "runtime leg rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) $(ls -la $K/runtime.wasm 2>/dev/null | awk '{print $5}') B · ks_lowered=$(wasm-objdump -x -j Export $K/runtime.wasm 2>/dev/null | grep -c '"ks_lowered"') · same as installed: $(cmp -s $K/runtime.wasm $V/src/vs/kernel/wasm/runtime.wasm && echo yes || echo no)"
log "DONE kernel leg"
