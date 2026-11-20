#!/bin/bash
# U2.2 COPY (L-TOOL, DRV row, PLAN SS8.3 TOOL-5): repointed from u2.1/drivers -- S= is durable ~/workspace scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session scratchpad and home paths are gone. Bodies are U2.1's, unchanged.
# c-speed U2.1, THE PORTS' RECORDS (procedure.md §1 step 5 for a kernel port; THE FOLD's chain, after
# docs/port-gap-closure/coordination/data/model-migration/act5-b3b/renc.sh): the two ports this unit changed —
# program_runtime (K1, rt-afn, K4p, the struct_alloc lockstep, K8's afn_pick) and boot (K8's WHY e4_frames arm) — re-encoded
# from the tree's sources by the tree's builder (the minter), each body held to the code entry wabt assembles from the same
# port's K1 DSL emit (kernel-encode-parity: all EQUAL), the port's records directory replaced whole, records.py check clean
# for the kernel records. Logs: vs/bench/runs-2026-11-06/u2/u2.2/build/renc.log and the work dir.
set -u -o pipefail
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}; V=$R/vs; W=.work/u2.2-renc; L=$V/bench/runs-2026-11-06/u2/u2.2/build
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
mkdir -p $L; cd $V; rm -rf $W; mkdir -p $W/out $W/refs
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
say(){ echo "$(ts) ET RENC $*" | tee -a $L/renc.log; }
die(){ say "STOP $*"; exit 1; }
cd $V
MINTER=$(sha256sum < src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
say "start · encoder (minter) ${MINTER:0:16} · load $(cut -d' ' -f1-3 /proc/loadavg)"
t0=$(date +%s); bash scripts/vs-wasm-leg --cli compile toolchain/kernel-encode.vs -o $W/kernel-encode.wasm > $W/compile-encode.log 2>&1 || die "kernel-encode compile ($W/compile-encode.log)"
say "kernel-encode.wasm $(sha256sum < $W/kernel-encode.wasm | cut -c1-16) $(( $(date +%s) - t0 )) s"
t0=$(date +%s); bash scripts/vs-wasm-leg --cli compile src/vs/kernel/wasm/wat-port.vs -o $W/wat-port.wasm > $W/compile-wat-port.log 2>&1 || die "wat-port compile"
say "wat-port.wasm $(sha256sum < $W/wat-port.wasm | cut -c1-16) $(( $(date +%s) - t0 )) s"
for p in ${PORTS:-program_runtime boot}; do
  case $p in boot) ns=vs.kernel.wasm.boot;; program_runtime) ns=vs.kernel.wasm.program-runtime;; esac
  t0=$(date +%s); rm -rf $W/emit-$p
  KERNEL_KEYSTREAM=1 timeout 1800 bash toolchain/dsl-emit $W/wat-port.wasm src/vs/kernel/wasm/$p.vs $W/$p-k1.wat $W/emit-$p > $W/emit-$p.log 2>&1 || die "$p K1 emit ($W/emit-$p.log)"
  wat2wasm --enable-threads --enable-exceptions $W/$p-k1.wat -o $W/refs/$p-ref.wasm || die "$p K1 reference: wat2wasm"
  say "$p K1 reference $(sha256sum < $W/refs/$p-ref.wasm | cut -c1-16) $(wc -c < $W/refs/$p-ref.wasm) B · $(( $(date +%s) - t0 )) s"
  d=$W/$p; rm -rf $d; t0=$(date +%s)
  KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census src/vs/kernel/wasm/$p.vs k1 $W/kernel-encode.wasm $d > $W/census-$p.log 2>&1 || die "$p census ($W/census-$p.log)"
  say "$p $(grep -E '^KERNEL-CENSUS' $W/census-$p.log | cut -c1-200) · $(( $(date +%s) - t0 )) s"
  grep -qE 'refused 0 · failed 0' $W/census-$p.log || die "$p: a refused or failed defn"
  python3 -I toolchain/kernel-encode-parity $W/refs/$p-ref.wasm $d/encode.out > $W/parity-$p.log 2>&1; rc=$?
  say "$p $(tail -1 $W/parity-$p.log)"; [ $rc = 0 ] || die "$p parity ($W/parity-$p.log)"
  python3 -I toolchain/kernel-records src/vs/kernel/wasm/$p.vs $ns $d $d/encode.out $MINTER $W/out > $W/records-$p.log 2>&1 || die "$p kernel-records ($W/records-$p.log)"
  say "$(tail -1 $W/records-$p.log)"
done
for p in ${PORTS:-program_runtime boot}; do ns=vs.kernel.wasm.${p//_/-}
  [ -d $W/out/$ns ] || die "no $ns written"; rm -rf records/$ns; cp -r $W/out/$ns records/$ns; done
python3 -I toolchain/records.py check records > $W/check.log 2>&1
say "$(grep -E '^RECORDS-CHECK-KERNEL' $W/check.log) · $(grep -E '^RECORDS-CHECK:' $W/check.log | cut -c1-140)"
grep -E 'RECORDS-STALE' $W/check.log | grep -E 'vs\.kernel\.wasm' | head -5 | tee -a $L/renc.log
say "RENC-DONE (the corpus files' records are re-minted by the corpus mint; their staleness is expected until then)"
