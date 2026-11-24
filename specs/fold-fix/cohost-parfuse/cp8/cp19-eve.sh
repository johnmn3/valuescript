#!/bin/bash
# CP19 item 3: the eve family re-minted on the landed pair's dev image (eve-mint: family replaced, `library`), its check,
# the served-stream bundle from the minted records, and the bundle installed alone (inst + quit), its rows counted
set -uo pipefail
T=${T:-/home/user/valuescript/.claude/worktrees/agent-a5c8f4cf82c71dee7}; D=$1; mkdir -p $D
export PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
cd $T
bash term/hosts/c/build --if-stale > $D/build.log 2>&1; say "vs-embed build --if-stale rc=$? $(tail -1 $D/build.log | cut -c1-160)"
key=$(sha256sum < src/vs/kernel/wasm/valuescript.wasm | cut -c1-16); rid=$(git rev-parse HEAD:records | cut -c1-16)
IMG=$HOME/.cache/vs-hosts/dev-image/$key-$rid/byform.wasm
say "eve-mint start · image $IMG ($(sha256sum < $IMG | cut -c1-16)) · load $(cut -d' ' -f1 /proc/loadavg) · avail $(df -h / | tail -1 | awk '{print $4}')"
s=$(date +%s)
toolchain/eve-mint toolchain/eve-closure.txt records $D/mint > $D/mint.log 2>&1; rc=$?
say "eve-mint rc=$rc $(( $(date +%s)-s ))s load $(cut -d' ' -f1 /proc/loadavg)"
grep -aE '^eve-mint|stale|doubled|definitions|REFUSED|^E ' $D/mint.log | head -30 | cut -c1-240
[ $rc = 0 ] || { say "EVE-MINT RED"; exit 1; }
s=$(date +%s); python3 toolchain/records.py check records > $D/check.log 2>&1; rc=$?
say "records.py check rc=$rc $(( $(date +%s)-s ))s"; tail -4 $D/check.log | cut -c1-240
rm -rf $D/mint/r0 $D/mint/reqs
# the bundle, from the minted records, and the install alone
rm -rf $D/b && mkdir -p $D/b/r0
s=$(date +%s); python3 toolchain/served-stream records records $D/b/s $T > $D/ss.log 2>&1; rc=$?
say "served-stream records rc=$rc $(( $(date +%s)-s ))s · eve.vsrb $(stat -c %s $D/b/s/eve.vsrb 2>/dev/null) B"; tail -3 $D/ss.log | cut -c1-200
cp $D/b/s/eve.vsrb $D/b/r0/ && : > $D/b/r0/x.vs
s=$(date +%s)
{ printf 'inst 6 8\neve.vsrb'; printf 'quit 4 0\n'; } | timeout -k 30 1800 term/hosts/c/vs-embed --exec-load abi --dir $D/b/r0::/ $IMG session lazy macros x.vs > $D/inst.rows 2> $D/inst.err; rc=$?
say "inst rc=$rc $(( $(date +%s)-s ))s · L rows $(grep -c '^L ' $D/inst.rows) · ran-trapped $(grep -c 'ran-trapped' $D/inst.rows) · E rows $(grep -c '^E ' $D/inst.rows) · I $(grep -a '^I ' $D/inst.rows | head -1 | cut -c1-160)"
grep -a -E '^E |ran-trapped' $D/inst.rows | head -8 | cut -c1-240; tail -2 $D/inst.err | cut -c1-200
say "EVE-END avail $(df -h / | tail -1 | awk '{print $4}')"
