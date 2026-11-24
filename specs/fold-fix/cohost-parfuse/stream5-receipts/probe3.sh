#!/usr/bin/env bash
# probe3.sh — THE LIBRARY MINT proven on a probe: boot K1 re-encode (ce51ce3794), check stale 0, :redef link over the probe
# kernel (/home/user/w/kleg), eve files 1-75 minted split under `macros library` into a base without their records, their
# subset bundle (served-stream records … <srcs>) installed with the first-trap embedder; traps counted
set -uo pipefail
VS=/home/user/valuescript; K=$VS/src/vs/kernel/wasm; KL=/home/user/w/kleg; cd $VS
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
say() { echo "PROBE3 $* · load $(cut -d' ' -f1-3 /proc/loadavg) ($(ts))"; }
M=$(sha256sum < $K/valuescript.wasm | cut -d' ' -f1)
rm -f .work/k/boot/encode.out; t0=$(date +%s)
KERNEL_KEYSTREAM=1 bash toolchain/kernel-census src/vs/kernel/wasm/boot.vs k1 .work/k/ke.wasm .work/k/boot > /home/user/w/k/boot4.log 2>&1 || { say "census FAILED"; exit 1; }
say "boot census $(( $(date +%s)-t0 )) s · $(tail -1 /home/user/w/k/boot4.log)"
rm -rf .work/k/boot/emit; /home/user/w/parity.sh boot | sed 's/^/PROBE3 /'
grep -q '0 differ' .work/k/boot/parity.log || { say "parity not clean"; exit 1; }
python3 toolchain/kernel-records src/vs/kernel/wasm/boot.vs vs.kernel.wasm.boot .work/k/boot .work/k/boot/encode.out $M records | sed 's/^/PROBE3 /'
python3 toolchain/records.py check records > /home/user/w/check5.log 2>&1
say "$(grep '^RECORDS-CHECK:' /home/user/w/check5.log | cut -c1-70)"
grep -q 'stale 0 · doubled 0' /home/user/w/check5.log || exit 1
cp -a $K/kernel.wasm $KL/kernel.shipped.wasm; cp -a $K/runtime.wasm $KL/runtime.shipped.wasm
cp -a $KL/kernel.wasm $K/kernel.wasm; cp -a $KL/runtime.wasm $K/runtime.wasm
P=/home/user/R/probe3; rm -rf $P; mkdir -p $P; cd /home/user/R
python3 vs/toolchain/records.py linkstream vs/records $P/stream > $P/linkstream.log 2>&1 || { say "linkstream FAILED"; cp -a $KL/kernel.shipped.wasm $K/kernel.wasm; cp -a $KL/runtime.shipped.wasm $K/runtime.wasm; exit 1; }
t0=$(date +%s)
VS_DECOMMISSIONED_FLOW=1 BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $P/link $P/stream > $P/link.out 2>&1; rc=$?
cp -a $KL/kernel.shipped.wasm $K/kernel.wasm; cp -a $KL/runtime.shipped.wasm $K/runtime.wasm
say "link rc $rc $(( $(date +%s)-t0 )) s · $(grep -E 'VALID|arm check rc|FATAL' $P/link.out | tr '\n' ' ' | cut -c1-200) · shipped kernel restored"
[ $rc = 0 ] || exit 1
IMG=$P/link/byform.wasm; say "IMAGE $(sha256sum < $IMG | cut -c1-16)"
O=/home/user/w/lib75; rm -rf $O; mkdir -p $O; head -n 75 $VS/toolchain/eve-closure.txt > $O/list
cp -a $VS/records $O/rec
t0=$(date +%s)
VS_CLI_SESSION_IMAGE=$IMG python3 $VS/toolchain/eve-mint-par $O/list $O/rec $O/w --groups 4 --jobs 4 > $O/mint.log 2>&1
say "lib75 mint rc $? $(( $(date +%s)-t0 )) s · $(grep -E 'removed|EVE-PAR (g[0-9]+: session|XCHECK)' $O/mint.log | tr '\n' ' ' | cut -c1-400)"
python3 $VS/toolchain/served-stream records $O/rec $O/s $VS $O/list > $O/stream.log 2>&1
say "lib75 stream rc $? · $(grep -E 'RECORDS-BUNDLE|SERVED-STREAM|link-flavored|Error' $O/stream.log | tr '\n' ' ' | cut -c1-300)"
[ -s $O/s/eve.vsrb ] || exit 1
mkdir -p $O/inst/r0 && cp $O/s/eve.vsrb $O/inst/r0/
t0=$(date +%s)
{ printf 'inst 6 8\neve.vsrb'; printf 'quit 7 0\n'; } | timeout 900 $VS/term/hosts/c/vs-embed --exec-load abi --dir $O/inst/r0::/ $IMG session lazy macros x.vs > $O/inst/rows 2> $O/inst/err
say "lib75 install rc $? $(( $(date +%s)-t0 )) s · ran $(grep -c ':ran' $O/inst/rows) · ran-trapped $(grep -c ran-trapped $O/inst/rows) · clo-cid traps $(grep -c 'ran-trapped.*text=clo-' $O/inst/rows) · E: $(grep '^E 6 ' $O/inst/rows | cut -c1-120)"
# the A side: the same 75 sources' subset bundle from the family minted WITHOUT `library` (evefull/fresh, probe 2)
B=/home/user/w/lib75/base-nolib; mkdir -p $B
python3 $VS/toolchain/served-stream records /home/user/w/evefull/fresh/rec $B/s $VS $O/list > $B/stream.log 2>&1
mkdir -p $B/inst/r0 && cp $B/s/eve.vsrb $B/inst/r0/ 2>/dev/null
{ printf 'inst 6 8\neve.vsrb'; printf 'quit 7 0\n'; } | timeout 900 $VS/term/hosts/c/vs-embed --exec-load abi --dir $B/inst/r0::/ /home/user/R/probe2/link/byform.wasm session lazy macros x.vs > $B/inst/rows 2> $B/inst/err
say "A (no library) install · ran-trapped $(grep -c ran-trapped $B/inst/rows) · clo-cid traps $(grep -c 'ran-trapped.*text=clo-' $B/inst/rows) · E: $(grep '^E 6 ' $B/inst/rows | cut -c1-120)"
