#!/usr/bin/env bash
# CP18's dev image over HEAD:records, by vs-wasm-leg macro_image_link's own commands
set -uo pipefail
VSROOT=/home/user/valuescript
key=$(sha256sum < $VSROOT/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)
rid=$(git -C $VSROOT rev-parse HEAD:records | cut -c1-16)
c=$HOME/.cache/vs-hosts/dev-image/$key-$rid
root=$VSROOT/.work/dev-image; w=work.dev
mkdir -p $root && ln -sfn ../.. $root/vs
echo "start $(TZ=America/New_York date '+%I:%M:%S %p ET') load $(cut -d' ' -f1-3 /proc/loadavg) -> $c"
cd $root && rm -rf $w && mkdir -p $w
t0=$(date +%s)
python3 vs/toolchain/records.py linkstream vs/records $w/stream || exit 1
echo "linkstream $(( $(date +%s)-t0 )) s"
BYFORM_LINK_POLICY=redef BYFORM_LINK_PURPOSE=macro-image KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $w/link $w/stream; rc=$?
echo "link rc $rc $(( $(date +%s)-t0 )) s"
[ $rc = 0 ] && mkdir -p $c && cp $w/link/byform.wasm $w/link/byform.symtab $c/ && { [ ! -f $w/link/byform.names ] || cp $w/link/byform.names $c/; } && echo "IMAGE $c/byform.wasm $(sha256sum < $c/byform.wasm | cut -c1-16)"
echo "end $(TZ=America/New_York date '+%I:%M:%S %p ET') load $(cut -d' ' -f1-3 /proc/loadavg)"
