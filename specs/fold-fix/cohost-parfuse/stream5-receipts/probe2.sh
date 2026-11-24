#!/usr/bin/env bash
# probe2.sh — the second probe (change list frozen: boot.vs rest-arm slice key; records.py late order; eve-mint-par
# body-qualified closure; position files off): boot K1 re-encode (census on 4 jobs, parity, records), check stale 0,
# linkstream, :redef link over the probe kernel of /home/user/w/kleg (no kernel source changed since), then the proof.
set -uo pipefail
VS=/home/user/valuescript; K=$VS/src/vs/kernel/wasm; KL=/home/user/w/kleg; cd $VS
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
say() { echo "PROBE2 $* · load $(cut -d' ' -f1-3 /proc/loadavg) ($(ts))"; }
M=$(sha256sum < $K/valuescript.wasm | cut -d' ' -f1)
rm -f .work/k/boot/encode.out; t0=$(date +%s)
KERNEL_KEYSTREAM=1 bash toolchain/kernel-census src/vs/kernel/wasm/boot.vs k1 .work/k/ke.wasm .work/k/boot > /home/user/w/k/boot2.census.log 2>&1 || { say "census FAILED"; exit 1; }
say "boot census $(( $(date +%s)-t0 )) s · $(tail -1 /home/user/w/k/boot2.census.log)"
rm -rf .work/k/boot/emit; /home/user/w/parity.sh boot | sed 's/^/PROBE2 /'
grep -q '0 differ' .work/k/boot/parity.log || { say "parity not clean"; exit 1; }
python3 toolchain/kernel-records src/vs/kernel/wasm/boot.vs vs.kernel.wasm.boot .work/k/boot .work/k/boot/encode.out $M records | sed 's/^/PROBE2 /'
python3 toolchain/records.py check records > /home/user/w/check4.log 2>&1
say "$(grep '^RECORDS-CHECK:' /home/user/w/check4.log | cut -c1-70)"
grep -q 'stale 0 · doubled 0' /home/user/w/check4.log || exit 1
cp -a $K/kernel.wasm $KL/kernel.shipped.wasm; cp -a $K/runtime.wasm $KL/runtime.shipped.wasm
cp -a $KL/kernel.wasm $K/kernel.wasm; cp -a $KL/runtime.wasm $K/runtime.wasm
P=/home/user/R/probe2; rm -rf $P; mkdir -p $P; cd /home/user/R
python3 vs/toolchain/records.py linkstream vs/records $P/stream > $P/linkstream.log 2>&1 || { say "linkstream FAILED"; cp -a $KL/kernel.shipped.wasm $K/kernel.wasm; cp -a $KL/runtime.shipped.wasm $K/runtime.wasm; exit 1; }
t0=$(date +%s)
VS_DECOMMISSIONED_FLOW=1 BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $P/link $P/stream > $P/link.out 2>&1; rc=$?
cp -a $KL/kernel.shipped.wasm $K/kernel.wasm; cp -a $KL/runtime.shipped.wasm $K/runtime.wasm
say "link rc $rc $(( $(date +%s)-t0 )) s · $(grep -E 'VALID|unresolved callees rc|arm check rc|FATAL' $P/link.out | tr '\n' ' ' | cut -c1-300) · shipped kernel restored"
[ $rc = 0 ] || exit 1
say "IMAGE $P/link/byform.wasm $(sha256sum < $P/link/byform.wasm | cut -c1-16)"
unset RECORDS_FORMS_POS
/home/user/w/proof.sh $P/link/byform.wasm $VS/records /home/user/w/proof2 75
