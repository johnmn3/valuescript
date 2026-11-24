#!/bin/bash
# the dev image of the landed pair: vs-wasm-leg's macro_image_link, run by hand (the same two commands, the same layout)
set -uo pipefail
T=${T:-/home/user/valuescript/.claude/worktrees/agent-a5c8f4cf82c71dee7}
export PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
key=$(sha256sum < $T/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16); rid=$(git -C $T rev-parse HEAD:records | cut -c1-16)
c=$HOME/.cache/vs-hosts/dev-image/$key-$rid; root=$T/.work/dev-image; w=work.cp19
say "dev image $c · load $(cut -d' ' -f1 /proc/loadavg) · avail $(df -h / | tail -1 | awk '{print $4}')"
mkdir -p $root && ln -sfn ../.. $root/vs || exit 1
cd $root && rm -rf $w && mkdir -p $w
s=$(date +%s)
python3 vs/toolchain/records.py linkstream vs/records $w/stream > $w/link.out 2>&1; rc=$?
say "linkstream rc=$rc $(( $(date +%s)-s ))s"; [ $rc = 0 ] || { tail -5 $w/link.out; exit 1; }
s=$(date +%s)
BYFORM_LINK_POLICY=redef BYFORM_LINK_PURPOSE=macro-image KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $w/link $w/stream >> $w/link.out 2>&1; rc=$?
say "byform-link (redef) rc=$rc $(( $(date +%s)-s ))s load $(cut -d' ' -f1 /proc/loadavg)"
tail -6 $w/link.out | cut -c1-220
[ $rc = 0 ] && [ -f $w/link/byform.wasm ] && [ -f $w/link/byform.symtab ] || exit 1
mkdir -p $c && cp $w/link/byform.wasm $w/link/byform.symtab $c/ && { [ ! -f $w/link/byform.names ] || cp $w/link/byform.names $c/; }
ls -la $c; sha256sum $c/byform.wasm | cut -c1-16
rm -rf $w
say "DEVIMG-END avail $(df -h / | tail -1 | awk '{print $4}')"
