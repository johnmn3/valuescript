#!/usr/bin/env bash
# kleg.sh — the probe's kernel leg (land-cp18.sh's `kernel` phase), then the :redef link, then stream 5's proof.
# The tree's kernel sources (stream 7's hamt/thread_word/atom, F2's tally/alloc/eve_core/header-map, runtime.vs) need
# exports CP18's kernel.wasm lacks (bake: kernel.hm_cur_init not a kernel export). The rebuilt kernel.wasm/runtime.wasm
# sit in src/vs/kernel/wasm only for this link: the shipped ones are saved first and restored after. Nothing committed.
set -uo pipefail
VS=/home/user/valuescript; K=$VS/src/vs/kernel/wasm; D=/home/user/w/kleg; mkdir -p $D
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
say() { echo "KLEG $* · load $(cut -d' ' -f1-3 /proc/loadavg) ($(ts))"; }
cp -a $K/kernel.wasm $D/kernel.shipped.wasm; cp -a $K/runtime.wasm $D/runtime.shipped.wasm
restore() { cp -a $D/kernel.shipped.wasm $K/kernel.wasm; cp -a $D/runtime.shipped.wasm $K/runtime.wasm; say "shipped kernel.wasm/runtime.wasm restored"; }
cd $VS
rm -rf $D/krb; mkdir -p $D/krb; t0=$(date +%s)
KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krb bash scripts/kernel-rebuild $D/kernel.wat 160 > $D/kernel-rebuild.log 2>&1 \
  || { say "kernel-rebuild FAILED: $(tail -2 $D/kernel-rebuild.log)"; exit 1; }
say "kernel-rebuild $(( $(date +%s)-t0 )) s"
wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $D/kernel.wat -o $D/kernel.wasm || { say "wat2wasm FAILED"; exit 1; }
wasm-objdump -x -j Export $D/kernel.wasm > $D/kernel.exports 2>/dev/null
grep -q '"ks_lowered"' $D/kernel.exports || { say "census: NOT K1"; exit 1; }
grep -q '"hm_cur_init"' $D/kernel.exports || { say "the rebuilt kernel lacks hm_cur_init"; exit 1; }
say "CENSUS ks_lowered present (K1): kernel.wasm $(sha256sum < $D/kernel.wasm | cut -c1-16) $(stat -c %s $D/kernel.wasm) B"
cp -a $D/kernel.wasm $K/kernel.wasm
t0=$(date +%s)
KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build runtime > $D/runtime-leg.log 2>&1 || { say "runtime leg FAILED: $(tail -2 $D/runtime-leg.log)"; restore; exit 1; }
wasm-objdump -x -j Export $K/runtime.wasm > $D/runtime.exports 2>/dev/null
grep -q '"ks_lowered"' $D/runtime.exports || { say "census: runtime.wasm NOT K1"; restore; exit 1; }
cp -a $K/runtime.wasm $D/runtime.wasm
say "runtime leg $(( $(date +%s)-t0 )) s · runtime.wasm $(sha256sum < $K/runtime.wasm | cut -c1-16) (K1)"
P=/home/user/R/probe; rm -rf $P/link; cd /home/user/R; t0=$(date +%s)
VS_DECOMMISSIONED_FLOW=1 BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $P/link $P/stream > $P/link.out 2>&1; rc=$?
say "link rc $rc $(( $(date +%s)-t0 )) s · $(grep -E 'VALID|UNRESOLVED|FATAL|CLEAN' $P/link.out | tail -3 | tr '\n' ' ')"
restore
[ $rc = 0 ] && [ -f $P/link/byform.wasm ] || exit 1
echo "IMAGE $P/link/byform.wasm $(sha256sum < $P/link/byform.wasm | cut -c1-16)"
/home/user/w/proof.sh $P/link/byform.wasm $VS/records /home/user/w/proof 75
