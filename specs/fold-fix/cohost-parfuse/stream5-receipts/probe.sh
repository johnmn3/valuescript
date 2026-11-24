#!/usr/bin/env bash
# probe.sh — the probe image for stream 5's proof (and item 2's bisect): program_runtime's K1 records, parity, check
# (stale 0), linkstream, one :redef link. VS_DECOMMISSIONED_FLOW=1: the proof needs a session image carrying boot.vs's
# sliced emit (a kernel port — not on the fast loop, procedure.md §1 step 3).
set -uo pipefail
VS=/home/user/valuescript; cd $VS
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
M=$(sha256sum < src/vs/kernel/wasm/valuescript.wasm | cut -d" " -f1)
echo "probe start $(ts) load $(cut -d' ' -f1-3 /proc/loadavg) minter $M"
python3 toolchain/kernel-records src/vs/kernel/wasm/program_runtime.vs vs.kernel.wasm.program-runtime .work/k/program_runtime .work/k/program_runtime/encode.out $M records || exit 1
/home/user/w/parity.sh program_runtime || exit 1
python3 toolchain/records.py check records > /home/user/w/check2.log 2>&1
grep '^RECORDS-CHECK:' /home/user/w/check2.log | cut -c1-90
grep -q 'stale 0 · doubled 0' /home/user/w/check2.log || { echo "probe: check not clean"; grep -iE 'stale' /home/user/w/check2.log | head; exit 1; }
P=/home/user/R/probe; rm -rf $P; mkdir -p $P
cd /home/user/R
t0=$(date +%s)
python3 vs/toolchain/records.py linkstream vs/records $P/stream > $P/linkstream.log 2>&1 || { tail -5 $P/linkstream.log; exit 1; }
echo "linkstream $(( $(date +%s)-t0 )) s"
t0=$(date +%s)
VS_DECOMMISSIONED_FLOW=1 BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $P/link $P/stream > $P/link.out 2>&1; rc=$?
echo "link rc $rc $(( $(date +%s)-t0 )) s · $(grep -E 'VALID|UNRESOLVED|FATAL' $P/link.out | tail -3 | tr '\n' ' ')"
[ -f $P/link/byform.wasm ] && echo "IMAGE $P/link/byform.wasm $(sha256sum < $P/link/byform.wasm | cut -c1-16)"
echo "probe end $(ts) load $(cut -d' ' -f1-3 /proc/loadavg)"
