#!/usr/bin/env bash
# PAIR-3 LINK, portable (finisher) — usage: land-pair3-link-local.sh <tree>
# Same steps as .work/land-pair3-linkonly2.sh but path-portable: pair-1
# tooling swap, linkstream, byform-link, byform-land, land sums.
set -u
export PATH=$HOME/.local/bin:$PATH
TREE=$1; VS=$TREE/vs; W=$VS/.work; cd "$VS" || exit 1
step() { echo "STEP $1 $(date -u +%FT%TZ)"; }
fail() { echo "PAIR3LINK-FAIL $1"; git -C "$TREE" checkout HEAD -- vs/src/vs/kernel/wasm/ 2>/dev/null; exit 1; }
step chk
python3 -I toolchain/records.py check records | tail -1 | grep -q "stale 0" || fail records-stale
SRC=$(git -C "$TREE" rev-parse HEAD); echo "SRC=$SRC"
step tooling-swap-pair1
git -C "$TREE" checkout a7f8941451 -- vs/src/vs/kernel/wasm/ || fail swap
sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -c1-16
export BAKE_PLAN=$W/linkstream
step linkstream
mkdir -p $W/p3s/link
timeout 600 python3 -I toolchain/records.py linkstream records $W/p3s/link/stream > $W/linkstream4.log 2>&1 || fail linkstream
tail -1 $W/linkstream4.log
step byform-link
timeout 7200 toolchain/byform-link $W/p3s/link $W/p3s/link/stream > $W/byform-link4.log 2>&1 || fail link
tail -2 $W/byform-link4.log
step byform-land
timeout 3600 toolchain/byform-land $W/p3s/link $SRC > $W/byform-land4.log 2>&1 || fail land
tail -3 $W/byform-land4.log
step sums
( cd $W/p3s/link/land && for f in *; do echo "$f $(sha256sum "$f" | cut -d' ' -f1)"; done )
echo "PAIR3LINK-DONE $(date -u +%FT%TZ)"
